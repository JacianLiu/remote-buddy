// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation
import os

/// Opt-in BTLEServer unified log reader used exclusively during the New Remote Probe wizard
/// when a user explicitly enables Bluetooth log capture for remotes whose short HID reports
/// are dropped by macOS before reaching IOHID.
///
/// Unlike the G9N9N production recovery reader, this probe reader does not restrict report
/// shapes to G9N9N layouts so unknown remotes' 1–16 byte reports can be observed and logged.
final class NewRemoteProbeBTLEServerReader: @unchecked Sendable {
    enum Event: Sendable {
        case report(reportID: UInt32, data: Data)
        case redacted(reportID: UInt32)
    }

    private let targetPeripheral: UUID?
    private let onEvent: @Sendable (Event) -> Void
    private let executableURL: URL
    private let arguments: [String]
    private let queue = DispatchQueue(label: "RemoteBuddy.NewRemoteProbeBTLEServerReader")
    private struct ResourceState {
        var running = false
        var process: Process?
        var output: FileHandle?
        var readSource: DispatchSourceRead?
    }

    private let resourceLock = OSAllocatedUnfairLock(initialState: ResourceState())
    private var lineBuffer = BTLEServerReportLog.LineBuffer()
    private var pendingIndications: [(peripheral: UUID, timestamp: TimeInterval)] = []

    init(
        targetPeripheral: UUID?,
        executableURL: URL = URL(fileURLWithPath: "/usr/bin/log"),
        arguments: [String] = [
            "stream", "--style", "ndjson", "--level", "debug",
            "--predicate", BTLEServerReportLog.predicate,
        ],
        onEvent: @escaping @Sendable (Event) -> Void
    ) {
        self.targetPeripheral = targetPeripheral
        self.executableURL = executableURL
        self.arguments = arguments
        self.onEvent = onEvent
    }

    deinit {
        let (readSource, process) = resourceLock.withLock { state -> (DispatchSourceRead?, Process?) in
            state.running = false
            let readSource = state.readSource
            let process = state.process
            state.readSource = nil
            state.output = nil
            state.process = nil
            return (readSource, process)
        }
        Self.tearDownResources(readSource: readSource, process: process, queue: queue)
    }

    var activeProcessIdentifierForTesting: Int32? {
        queue.sync {
            resourceLock.withLock { $0.process?.processIdentifier }
        }
    }

    func start() {
        let shouldStart = resourceLock.withLock { state -> Bool in
            guard !state.running else { return false }
            state.running = true
            return true
        }
        guard shouldStart else { return }

        queue.async { [weak self] in
            self?.launch()
        }
    }

    func stop() {
        resourceLock.withLock { $0.running = false }
        queue.async { [weak self] in
            guard let self else { return }
            self.releaseResources()
            self.lineBuffer.reset()
            self.pendingIndications.removeAll()
        }
    }

    private func launch() {
        guard resourceLock.withLock({ $0.running && $0.process == nil }) else { return }
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        let pipe = Pipe()
        let output = pipe.fileHandleForReading
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        lineBuffer.reset()
        pendingIndications.removeAll()

        do {
            try process.run()
            try? pipe.fileHandleForWriting.close()
            let fd = output.fileDescriptor
            let flags = fcntl(fd, F_GETFL)
            if flags >= 0 {
                _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            }
            let readSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            readSource.setEventHandler { [weak self] in
                self?.drainOutput(from: fd)
            }
            readSource.setCancelHandler {
                try? output.close()
            }
            let installed = resourceLock.withLock { state -> Bool in
                guard state.running, state.process == nil else { return false }
                state.process = process
                state.output = output
                state.readSource = readSource
                return true
            }
            if installed {
                readSource.resume()
            } else {
                readSource.cancel()
                readSource.resume()
                Self.tearDownResources(readSource: nil, process: process, queue: queue)
            }
        } catch {
            try? pipe.fileHandleForWriting.close()
            try? output.close()
            resourceLock.withLock { $0.running = false }
        }
    }

    private func drainOutput(from fd: Int32) {
        guard resourceLock.withLock({ $0.running }) else { return }
        var chunk = Data(count: 16 * 1_024)
        let bytesRead = chunk.withUnsafeMutableBytes { rawBuffer -> Int in
            guard let base = rawBuffer.baseAddress else { return -1 }
            return Darwin.read(fd, base, rawBuffer.count)
        }
        if bytesRead > 0 {
            chunk.count = bytesRead
            lineBuffer.append(
                chunk,
                shouldContinue: { self.resourceLock.withLock { $0.running } },
                onTruncated: {},
                onLine: { [weak self] lineData in
                    self?.processLine(lineData)
                }
            )
        } else if bytesRead == 0 || (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) {
            releaseResources()
        }
    }

    private func processLine(_ lineData: Data) {
        guard let line = String(data: lineData, encoding: .utf8),
              let parsed = BTLEServerReportLog.parse(ndjsonLine: line)
        else { return }

        switch parsed {
        case let .indication(peripheral, timestamp):
            pendingIndications.removeAll { timestamp - $0.timestamp > BTLEServerReportLog.attributionWindow }
            pendingIndications.append((peripheral, timestamp))

        case let .redactedReport(reportID, timestamp):
            pendingIndications.removeAll { timestamp - $0.timestamp > BTLEServerReportLog.attributionWindow }
            let matchedTarget = isAttributedToTarget(at: timestamp, allowUnattributedWhenRedacted: true)
            guard matchedTarget else { return }
            DispatchQueue.main.async { [onEvent] in
                onEvent(.redacted(reportID: reportID))
            }

        case let .report(report, timestamp):
            pendingIndications.removeAll { timestamp - $0.timestamp > BTLEServerReportLog.attributionWindow }
            let matchedTarget = isAttributedToTarget(at: timestamp, allowUnattributedWhenRedacted: false)
            guard matchedTarget else { return }
            DispatchQueue.main.async { [onEvent] in
                onEvent(.report(reportID: report.reportID, data: report.data))
            }
        }
    }

    static func consumeAttribution(
        at timestamp: TimeInterval,
        targetPeripheral: UUID?,
        pendingIndications: inout [(peripheral: UUID, timestamp: TimeInterval)],
        allowUnattributedWhenRedacted: Bool
    ) -> Bool {
        let validIndices = pendingIndications.indices.filter { index in
            let delta = timestamp - pendingIndications[index].timestamp
            return delta >= -0.005 && delta <= BTLEServerReportLog.attributionWindow
        }
        if !validIndices.isEmpty {
            let distinct = Set(validIndices.map { pendingIndications[$0].peripheral })
            guard distinct.count == 1, let only = distinct.first else { return false }
            pendingIndications.remove(at: validIndices[0])
            if let targetPeripheral {
                return only == targetPeripheral
            }
            return true
        }
        // When the logging profile is not installed, bluetoothd also redacts the peripheral UUID.
        if allowUnattributedWhenRedacted {
            return true
        }
        // Accept dispatch-less all-zero release reports when no other device was active.
        return pendingIndications.isEmpty && targetPeripheral == nil
    }

    static func isAttributedToTarget(
        at timestamp: TimeInterval,
        targetPeripheral: UUID?,
        pendingIndications: [(peripheral: UUID, timestamp: TimeInterval)],
        allowUnattributedWhenRedacted: Bool
    ) -> Bool {
        var copy = pendingIndications
        return consumeAttribution(
            at: timestamp,
            targetPeripheral: targetPeripheral,
            pendingIndications: &copy,
            allowUnattributedWhenRedacted: allowUnattributedWhenRedacted
        )
    }

    private func isAttributedToTarget(at timestamp: TimeInterval, allowUnattributedWhenRedacted: Bool) -> Bool {
        Self.consumeAttribution(
            at: timestamp,
            targetPeripheral: targetPeripheral,
            pendingIndications: &pendingIndications,
            allowUnattributedWhenRedacted: allowUnattributedWhenRedacted
        )
    }

    private func releaseResources() {
        let (readSource, process) = resourceLock.withLock { state -> (DispatchSourceRead?, Process?) in
            let readSource = state.readSource
            let process = state.process
            state.readSource = nil
            state.output = nil
            state.process = nil
            return (readSource, process)
        }
        Self.tearDownResources(readSource: readSource, process: process, queue: queue)
    }

    private static func tearDownResources(
        readSource: DispatchSourceRead?,
        process: Process?,
        queue: DispatchQueue
    ) {
        readSource?.cancel()
        guard let process, process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        if pid > 0 {
            queue.asyncAfter(deadline: .now() + .milliseconds(150)) {
                if process.isRunning {
                    _ = Darwin.kill(pid, SIGKILL)
                }
            }
        }
    }
}
