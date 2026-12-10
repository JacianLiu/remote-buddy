// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CoreBluetooth
import Foundation
import IOKit.hid

private final class NewRemoteProbeHIDContext {
    weak var controller: NewRemoteProbeController?
    init(_ controller: NewRemoteProbeController) {
        self.controller = controller
    }
}

private func probeHIDInputReportCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    type: IOHIDReportType,
    reportID: UInt32,
    report: UnsafeMutablePointer<UInt8>,
    reportLength: CFIndex
) {
    nonisolated(unsafe) let context = context
    let data = reportLength > 0 ? Data(bytes: report, count: reportLength) : Data()
    MainActor.assumeIsolated {
        guard result == kIOReturnSuccess, let context else { return }
        let holder = Unmanaged<NewRemoteProbeHIDContext>.fromOpaque(context).takeUnretainedValue()
        holder.controller?.handleHIDInputReport(reportID: Int(reportID), data: data)
    }
}

private func probeHIDInputValueCallback(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    value: IOHIDValue
) {
    nonisolated(unsafe) let context = context
    let element = IOHIDValueGetElement(value)
    let reportID = Int(IOHIDElementGetReportID(element))
    let usagePage = Int(IOHIDElementGetUsagePage(element))
    let usage = Int(IOHIDElementGetUsage(element))
    let intValue = IOHIDValueGetIntegerValue(value)
    MainActor.assumeIsolated {
        guard result == kIOReturnSuccess, let context else { return }
        let holder = Unmanaged<NewRemoteProbeHIDContext>.fromOpaque(context).takeUnretainedValue()
        holder.controller?.handleHIDInputValue(
            reportID: reportID,
            usagePage: usagePage,
            usage: usage,
            integerValue: intValue
        )
    }
}

@MainActor
final class NewRemoteProbeController: NSObject, ObservableObject {
    @Published var step: NewRemoteProbeStep = .selectDevice
    @Published var userBrandName: String = ""
    @Published var userModelLabel: String = ""
    @Published var userNotes: String = ""

    @Published private(set) var bluetoothAuthorization: CBManagerAuthorization = CBManager.authorization
    @Published private(set) var bluetoothState: CBManagerState = .unknown
    @Published private(set) var inputMonitoringGranted: Bool = HIDRemoteMonitor.isInputMonitoringGranted

    @Published private(set) var bleCandidates: [NewRemoteProbeBLECandidate] = []
    @Published private(set) var hidCandidates: [NewRemoteProbeHIDCandidate] = []
    @Published var selectedBLEID: UUID? {
        didSet {
            if let selectedBLEID,
               let ble = bleCandidates.first(where: { $0.id == selectedBLEID }),
               selectedHIDID == nil,
               let match = NewRemoteProbeCandidateMatcher.bestHIDMatch(for: ble, among: hidCandidates) {
                selectedHIDID = match.id
            }
        }
    }
    @Published var selectedHIDID: String?

    @Published private(set) var isProbingBluetooth = false
    @Published private(set) var bleProbeCompleted = false
    @Published private(set) var bleProbeError: String?
    @Published private(set) var bleMetadata = NewRemoteProbeDeviceMetadata()
    @Published private(set) var gattServices: [NewRemoteProbeGATTService] = []
    @Published private(set) var atvvSummary = NewRemoteProbeATVVSummary()

    @Published private(set) var isCapturingHID = false
    @Published private(set) var hidCaptureError: String?
    @Published var activeButtonID: String = NewRemoteProbeButtonSlot.ok.rawValue
    @Published private(set) var buttonRecords: [NewRemoteProbeButtonRecord] = NewRemoteProbeButtonSlot.allCases.map {
        NewRemoteProbeButtonRecord(slot: $0)
    }
    @Published var isCapturingFreeformButton = false
    @Published var freeformButtonLabel: String = ""
    @Published private(set) var freeformButtonEvents: [NewRemoteProbeHIDEventSample] = []
    @Published private(set) var freeformButtonMacOSKeyEvents: [NewRemoteProbeMacOSKeyEvent] = []
    @Published private(set) var freeformButtonBTLEEvents: [NewRemoteProbeBTLEServerEvent] = []

    @Published var btleLogCaptureEnabled = false
    @Published private(set) var btleLogProfileStatus: BluetoothLoggingProfileStatus = .unknown
    @Published private(set) var btleLogRedactedObserved = false

    @Published private(set) var activeVoiceTestMode: NewRemoteProbeVoiceTestMode?
    @Published private(set) var tapVoiceAttempt = NewRemoteProbeVoiceModeAttempt(mode: .tapMode)
    @Published private(set) var holdVoiceAttempt = NewRemoteProbeVoiceModeAttempt(mode: .holdMode)
    @Published private(set) var hostInitiatedVoiceAttempt = NewRemoteProbeVoiceModeAttempt(mode: .hostInitiatedMicOpen)

    @Published private(set) var probeLogLines: [String] = []
    @Published private(set) var renderedReportText: String = ""

    private var centralManager: CBCentralManager?
    private var peripheralsByID: [UUID: CBPeripheral] = [:]
    private var connectedPeripheral: CBPeripheral?
    private var atvvTransmitCharacteristic: CBCharacteristic?
    private var atvvAudioCharacteristic: CBCharacteristic?
    private var atvvControlCharacteristic: CBCharacteristic?
    private var parsedATVVCapabilities: ATVVCapabilities?
    private var pendingServiceDiscoveries = 0
    private var pendingCharacteristicReads = 0
    private var bleProbeTimeoutTask: Task<Void, Never>?
    private var shouldMaintainBLEConnection = false
    private var isReconnectingBLE = false
    private var pendingHostMicOpenAfterReconnect = false
    private var voiceMicOpenDelayTask: Task<Void, Never>?
    private var voiceMicOpenFallbackTask: Task<Void, Never>?
    private var voiceCaptureStartUptime: TimeInterval = 0
    private var activeVoiceSessionID: UInt8 = 0
    private var buttonCaptureStartUptime: TimeInterval = 0
    private var sessionStartUptime: TimeInterval = ProcessInfo.processInfo.systemUptime

    private var hidManager: IOHIDManager?
    private var hidContext: NewRemoteProbeHIDContext?
    private var hidOpaqueContext: Unmanaged<NewRemoteProbeHIDContext>?
    private var localKeyEventMonitor: Any?
    private var btleServerLogReader: NewRemoteProbeBTLEServerReader?
    private(set) var btleLogCaptureGeneration: UInt64 = 0

    private static let discoveryServiceUUIDs: [CBUUID] = [
        CBUUID(string: ATVVProtocol.serviceUUID),
        CBUUID(string: "1812"), // HID over GATT
        CBUUID(string: "180A"), // Device Information
        CBUUID(string: "180F"), // Battery
    ]

    private static let readableDISCharacteristicUUIDs: Set<String> = [
        "2A29", "2A24", "2A26", "2A27", "2A28", "2A50", "2A19",
    ]

    var selectedBLECandidate: NewRemoteProbeBLECandidate? {
        guard let selectedBLEID else { return nil }
        return bleCandidates.first { $0.id == selectedBLEID }
    }

    var selectedHIDCandidate: NewRemoteProbeHIDCandidate? {
        guard let selectedHIDID else { return nil }
        return hidCandidates.first { $0.id == selectedHIDID }
    }

    var canProceedFromDeviceSelection: Bool {
        selectedBLECandidate != nil || selectedHIDCandidate != nil
    }

    var standardButtonRecords: [NewRemoteProbeButtonRecord] {
        buttonRecords.filter { $0.slot != nil }
    }

    var customButtonRecords: [NewRemoteProbeButtonRecord] {
        buttonRecords.filter { $0.slot == nil }
    }

    var completedStandardButtonCount: Int {
        standardButtonRecords.filter { $0.status != .pending }.count
    }

    var remainingStandardButtonCount: Int {
        standardButtonRecords.count - completedStandardButtonCount
    }

    var allStandardButtonsResolved: Bool {
        !standardButtonRecords.isEmpty && remainingStandardButtonCount == 0
    }

    var noResponseStandardButtonCount: Int {
        standardButtonRecords.filter { $0.status == .noIOHIDEvent }.count
    }

    var shouldSuggestBTLEServerLogRecovery: Bool {
        noResponseStandardButtonCount > 0 && !btleLogCaptureEnabled
    }

    var hasUnsavedFreeformDraft: Bool {
        isCapturingFreeformButton && (
            !freeformButtonLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !freeformButtonEvents.isEmpty ||
            !freeformButtonMacOSKeyEvents.isEmpty ||
            !freeformButtonBTLEEvents.isEmpty
        )
    }

    var canProceedFromStandardButtons: Bool {
        allStandardButtonsResolved
    }

    var canProceedFromCustomButtons: Bool {
        !hasUnsavedFreeformDraft
    }

    var activeButtonRecord: NewRemoteProbeButtonRecord? {
        buttonRecords.first { $0.id == activeButtonID }
    }

    var isCapturingVoice: Bool {
        activeVoiceTestMode != nil
    }

    func startSession() {
        sessionStartUptime = ProcessInfo.processInfo.systemUptime
        refreshPermissionsAndCandidates()
        if centralManager == nil, CBManager.authorization == .allowedAlways {
            centralManager = CBCentralManager(
                delegate: self,
                queue: nil,
                options: [CBCentralManagerOptionShowPowerAlertKey: false]
            )
        }
    }

    func stopAll() {
        bleProbeTimeoutTask?.cancel()
        bleProbeTimeoutTask = nil
        voiceMicOpenDelayTask?.cancel()
        voiceMicOpenDelayTask = nil
        voiceMicOpenFallbackTask?.cancel()
        voiceMicOpenFallbackTask = nil
        pendingHostMicOpenAfterReconnect = false
        shouldMaintainBLEConnection = false
        isReconnectingBLE = false
        stopVoiceCapture()
        stopBTLELogCapture()
        stopHIDCapture()
        stopMacOSKeyMonitor()
        if let peripheral = connectedPeripheral {
            centralManager?.cancelPeripheralConnection(peripheral)
            connectedPeripheral = nil
        }
        isProbingBluetooth = false
    }

    isolated deinit {
        stopAll()
    }

    func refreshPermissionsAndCandidates() {
        bluetoothAuthorization = CBManager.authorization
        inputMonitoringGranted = HIDRemoteMonitor.isInputMonitoringGranted
        if centralManager == nil,
           bluetoothAuthorization == .allowedAlways || bluetoothAuthorization == .notDetermined {
            centralManager = CBCentralManager(
                delegate: self,
                queue: nil,
                options: [CBCentralManagerOptionShowPowerAlertKey: false]
            )
        }
        refreshHIDCandidates()
        refreshBLECandidates()
    }

    func refreshHIDCandidates() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, nil)
        let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let pairedNames = RemoteDeviceNameReader.readHIDNames()
        var byID: [String: NewRemoteProbeHIDCandidate] = [:]

        for device in devices {
            guard let transport = IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String,
                  transport.lowercased().contains("bluetooth"),
                  let identity = RemoteHIDIdentity.read(from: device)
            else { continue }

            let page = (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsagePageKey as CFString) as? NSNumber)?.intValue
            let usage = (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsageKey as CFString) as? NSNumber)?.intValue
            let fingerprint = HIDRemoteMonitor.fingerprint(for: device)
            let product = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = (fingerprint.flatMap { pairedNames[$0]?.name } ?? product)
                .flatMap { $0.isEmpty ? nil : $0 } ?? String(format: "HID %04X:%04X", identity.vendorID, identity.productID)
            let version = RemoteHIDIdentity.readVersionNumber(from: device)
            let maxInput = (IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? NSNumber)?.intValue
            let descriptorData = IOHIDDeviceGetProperty(device, kIOHIDReportDescriptorKey as CFString) as? Data
            let descriptorHex = descriptorData.flatMap { $0.isEmpty ? nil : $0.map { String(format: "%02X", $0) }.joined() }
            let key = "\(fingerprint ?? resolvedName)-\(identity.vendorID)-\(identity.productID)"

            if let existing = byID[key] {
                let existingHasDescriptor = existing.reportDescriptorHex != nil
                let candidateHasDescriptor = descriptorHex != nil
                if existingHasDescriptor && !candidateHasDescriptor { continue }
                if existing.primaryUsagePage == 0x0C && page != 0x0C { continue }
            }

            byID[key] = NewRemoteProbeHIDCandidate(
                id: key,
                name: resolvedName,
                identity: identity,
                versionNumber: version,
                primaryUsagePage: page,
                primaryUsage: usage,
                maxInputReportSize: maxInput,
                reportDescriptorHex: descriptorHex,
                transport: transport
            )
        }

        hidCandidates = byID.values.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        if let selectedHIDID, !hidCandidates.contains(where: { $0.id == selectedHIDID }) {
            self.selectedHIDID = nil
        }
        if selectedHIDID == nil, hidCandidates.count == 1 {
            selectedHIDID = hidCandidates.first?.id
        }
    }

    func refreshBLECandidates() {
        guard let central = centralManager, central.state == .poweredOn else {
            bleCandidates = []
            return
        }
        var matchedServicesByID: [UUID: Set<String>] = [:]
        var discoveredPeripherals: [UUID: CBPeripheral] = [:]

        for serviceUUID in Self.discoveryServiceUUIDs {
            let peripherals = central.retrieveConnectedPeripherals(withServices: [serviceUUID])
            for peripheral in peripherals {
                discoveredPeripherals[peripheral.identifier] = peripheral
                matchedServicesByID[peripheral.identifier, default: []].insert(serviceUUID.uuidString)
            }
        }

        peripheralsByID = discoveredPeripherals
        bleCandidates = discoveredPeripherals.values.map { peripheral in
            let name = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (name?.isEmpty == false ? name! : "Unnamed BLE (\(peripheral.identifier.uuidString.prefix(8)))")
            let services = Array(matchedServicesByID[peripheral.identifier] ?? []).sorted()
            return NewRemoteProbeBLECandidate(
                id: peripheral.identifier,
                name: displayName,
                matchedServiceUUIDs: services
            )
        }.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }

        if let selectedBLEID, !bleCandidates.contains(where: { $0.id == selectedBLEID }) {
            self.selectedBLEID = nil
        }
        if selectedBLEID == nil, bleCandidates.count == 1 {
            selectedBLEID = bleCandidates.first?.id
        }
    }

    // MARK: - Step Navigation

    func advanceFromDeviceSelection() {
        step = .probeBluetooth
        startBluetoothProbe()
    }

    func advanceToStandardButtons() {
        bleProbeTimeoutTask?.cancel()
        bleProbeTimeoutTask = nil
        isProbingBluetooth = false
        buttonCaptureStartUptime = ProcessInfo.processInfo.systemUptime
        step = .captureStandardButtons
        startHIDCapture()
        startMacOSKeyMonitor()
        refreshBTLELogProfileStatus()
    }

    func advanceToCustomButtons() {
        cancelFreeformButtonCapture()
        buttonCaptureStartUptime = ProcessInfo.processInfo.systemUptime
        step = .captureCustomButtons
        if selectedHIDCandidate != nil, !isCapturingHID {
            startHIDCapture()
        }
        startMacOSKeyMonitor()
    }

    func advanceToVoiceCapture() {
        cancelFreeformButtonCapture()
        stopBTLELogCapture()
        step = .captureVoice
        if selectedHIDCandidate != nil, !isCapturingHID {
            startHIDCapture()
        }
        startMacOSKeyMonitor()
        if let peripheral = connectedPeripheral,
           peripheral.state != .connected,
           shouldMaintainBLEConnection,
           centralManager?.state == .poweredOn,
           peripheral.state != .connecting {
            centralManager?.connect(peripheral, options: nil)
            log("BLE reconnect triggered on entering voice step")
        }
    }

    func advanceToReviewAndExport() {
        stopVoiceCapture()
        stopBTLELogCapture()
        stopHIDCapture()
        stopMacOSKeyMonitor()
        rebuildRenderedReport()
        step = .reviewAndExport
    }

    func goBack() {
        switch step {
        case .selectDevice:
            break
        case .probeBluetooth:
            bleProbeTimeoutTask?.cancel()
            bleProbeTimeoutTask = nil
            shouldMaintainBLEConnection = false
            isReconnectingBLE = false
            isProbingBluetooth = false
            step = .selectDevice
        case .captureStandardButtons:
            stopBTLELogCapture()
            stopHIDCapture()
            stopMacOSKeyMonitor()
            step = .probeBluetooth
        case .captureCustomButtons:
            cancelFreeformButtonCapture()
            buttonCaptureStartUptime = ProcessInfo.processInfo.systemUptime
            step = .captureStandardButtons
            ensureCaptureActiveForCurrentStep()
        case .captureVoice:
            stopVoiceCapture()
            buttonCaptureStartUptime = ProcessInfo.processInfo.systemUptime
            step = .captureCustomButtons
            ensureCaptureActiveForCurrentStep()
        case .reviewAndExport:
            step = .captureVoice
            ensureCaptureActiveForCurrentStep()
        }
    }

    private func ensureCaptureActiveForCurrentStep() {
        switch step {
        case .captureStandardButtons, .captureCustomButtons:
            if selectedHIDCandidate != nil, !isCapturingHID {
                startHIDCapture()
            }
            startMacOSKeyMonitor()
            if btleLogCaptureEnabled, btleServerLogReader == nil {
                startBTLELogCapture()
            }
        case .captureVoice:
            if selectedHIDCandidate != nil, !isCapturingHID {
                startHIDCapture()
            }
            startMacOSKeyMonitor()
        case .selectDevice, .probeBluetooth, .reviewAndExport:
            break
        }
    }

    func refreshBTLELogProfileStatus() {
        Task { @MainActor [weak self] in
            let status = await BluetoothLoggingProfileService.detectInstalledStatus()
            self?.btleLogProfileStatus = status
        }
    }

    func setBTLELogCaptureEnabled(_ enabled: Bool) {
        btleLogCaptureEnabled = enabled
        if enabled {
            btleLogRedactedObserved = false
            refreshBTLELogProfileStatus()
            startBTLELogCapture()
        } else {
            stopBTLELogCapture()
        }
    }

    private func startBTLELogCapture() {
        stopBTLELogCapture()
        let captureGeneration = btleLogCaptureGeneration
        let reader = NewRemoteProbeBTLEServerReader(targetPeripheral: selectedBLEID) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleBTLEServerLogEvent(event, generation: captureGeneration)
            }
        }
        btleServerLogReader = reader
        reader.start()
        log("BTLE_LOG capture started target=\(selectedBLEID?.uuidString ?? "any")")
    }

    func stopBTLELogCapture() {
        btleLogCaptureGeneration &+= 1
        if let reader = btleServerLogReader {
            reader.stop()
            btleServerLogReader = nil
            log("BTLE_LOG capture stopped")
        }
    }

    func handleBTLEServerLogEvent(
        _ event: NewRemoteProbeBTLEServerReader.Event,
        generation: UInt64
    ) {
        guard btleLogCaptureEnabled,
              generation == btleLogCaptureGeneration,
              step == .captureStandardButtons || step == .captureCustomButtons
        else { return }
        let elapsed = elapsedMs(since: buttonCaptureStartUptime)
        let sample: NewRemoteProbeBTLEServerEvent
        switch event {
        case let .report(reportID, data):
            let hex = data.map { String(format: "%02X", $0) }.joined(separator: " ")
            sample = NewRemoteProbeBTLEServerEvent(
                elapsedMilliseconds: elapsed,
                reportID: Int(reportID),
                byteCount: data.count,
                rawHex: hex,
                isRedacted: false
            )
        case let .redacted(reportID):
            btleLogRedactedObserved = true
            sample = NewRemoteProbeBTLEServerEvent(
                elapsedMilliseconds: elapsed,
                reportID: Int(reportID),
                byteCount: nil,
                rawHex: nil,
                isRedacted: true
            )
        }

        if step == .captureCustomButtons {
            if isCapturingFreeformButton, freeformButtonBTLEEvents.count < 20 {
                freeformButtonBTLEEvents.append(sample)
            }
            return
        }

        guard let index = buttonRecords.firstIndex(where: { $0.id == activeButtonID && $0.slot != nil }) else { return }
        if buttonRecords[index].btleServerEvents.count < 20 {
            buttonRecords[index].btleServerEvents.append(sample)
            if sample.shouldMarkButtonCaptured {
                buttonRecords[index].status = .captured
            }
        }
    }

    // MARK: - Step 2: BLE / GATT / ATVV Probe

    func startBluetoothProbe() {
        bleProbeTimeoutTask?.cancel()
        voiceMicOpenDelayTask?.cancel()
        voiceMicOpenDelayTask = nil
        voiceMicOpenFallbackTask?.cancel()
        voiceMicOpenFallbackTask = nil
        pendingHostMicOpenAfterReconnect = false
        shouldMaintainBLEConnection = false
        isReconnectingBLE = false
        bleProbeError = nil
        bleProbeCompleted = false
        bleMetadata = NewRemoteProbeDeviceMetadata()
        gattServices = []
        atvvSummary = NewRemoteProbeATVVSummary()
        atvvTransmitCharacteristic = nil
        atvvAudioCharacteristic = nil
        atvvControlCharacteristic = nil
        parsedATVVCapabilities = nil
        pendingServiceDiscoveries = 0
        pendingCharacteristicReads = 0

        guard let selectedBLEID, let peripheral = peripheralsByID[selectedBLEID], let central = centralManager else {
            log("BLE probe skipped: no BLE peripheral selected")
            bleProbeCompleted = true
            return
        }

        shouldMaintainBLEConnection = true
        bleMetadata.bleName = peripheral.name ?? selectedBLECandidate?.name
        isProbingBluetooth = true
        connectedPeripheral = peripheral
        peripheral.delegate = self
        log("BLE connecting peripheral=\(bleMetadata.bleName ?? "unknown")")
        central.connect(peripheral, options: nil)

        bleProbeTimeoutTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(12))
            } catch {
                return
            }
            guard let self, self.isProbingBluetooth else { return }
            self.isProbingBluetooth = false
            self.bleProbeCompleted = true
            if self.atvvSummary.serviceDetected && self.atvvSummary.getCapsResponseHex == nil {
                self.atvvSummary.errorDescription = "get_caps_timeout"
            }
            self.log("BLE probe finished via timeout")
        }
    }

    // MARK: - Step 3: Non-Exclusive HID + macOS KeyCode Capture

    func startHIDCapture() {
        stopHIDCapture()
        hidCaptureError = nil

        guard let hidCandidate = selectedHIDCandidate else {
            hidCaptureError = "no_hid_device_selected"
            log("HID capture skipped: no HID candidate selected")
            return
        }

        guard HIDRemoteMonitor.isInputMonitoringGranted else {
            hidCaptureError = "input_monitoring_not_granted"
            log("HID capture blocked: input monitoring permission not granted")
            return
        }

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let holder = NewRemoteProbeHIDContext(self)
        hidContext = holder
        let unmanaged = Unmanaged.passRetained(holder)
        hidOpaqueContext = unmanaged
        let context = unmanaged.toOpaque()

        IOHIDManagerSetDeviceMatching(manager, hidCandidate.identity.matchingDictionary as CFDictionary)
        IOHIDManagerRegisterInputReportCallback(manager, probeHIDInputReportCallback, context)
        IOHIDManagerRegisterInputValueCallback(manager, probeHIDInputValueCallback, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

        let openResult = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard openResult == kIOReturnSuccess else {
            IOHIDManagerRegisterInputReportCallback(manager, nil, nil)
            IOHIDManagerRegisterInputValueCallback(manager, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            unmanaged.release()
            hidOpaqueContext = nil
            hidContext = nil
            hidCaptureError = "iohid_open_failed_\(openResult)"
            log("HID capture open failed result=\(openResult)")
            return
        }

        hidManager = manager
        isCapturingHID = true
        buttonCaptureStartUptime = ProcessInfo.processInfo.systemUptime
        log("HID capture started vid_pid=\(hidCandidate.vidPidLabel) exclusive=false")
    }

    func stopHIDCapture() {
        if let manager = hidManager {
            IOHIDManagerRegisterInputReportCallback(manager, nil, nil)
            IOHIDManagerRegisterInputValueCallback(manager, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            hidManager = nil
        }
        hidContext?.controller = nil
        hidContext = nil
        if let opaque = hidOpaqueContext {
            opaque.release()
            hidOpaqueContext = nil
        }
        isCapturingHID = false
    }

    func startMacOSKeyMonitor() {
        guard localKeyEventMonitor == nil else { return }
        localKeyEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .keyUp, .flagsChanged, .systemDefined]
        ) { [weak self] event in
            guard let self else { return event }
            return self.handleLocalNSEvent(event)
        }
    }

    func stopMacOSKeyMonitor() {
        if let monitor = localKeyEventMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyEventMonitor = nil
        }
    }

    private func handleLocalNSEvent(_ event: NSEvent) -> NSEvent? {
        guard step == .captureStandardButtons || step == .captureCustomButtons || (step == .captureVoice && activeVoiceTestMode != nil) else {
            return event
        }

        // Allow normal typing when a text field in the wizard has focus.
        if event.type != .systemDefined,
           let firstResponder = NSApp.keyWindow?.firstResponder,
           firstResponder is NSTextView || firstResponder is NSTextField {
            return event
        }

        guard let sample = buildMacOSKeySample(from: event) else {
            return event
        }

        if step == .captureVoice, let mode = activeVoiceTestMode {
            appendVoiceMacOSKeyEvent(sample, for: mode)
            return event.type == .systemDefined ? event : nil
        }

        if step == .captureCustomButtons {
            if isCapturingFreeformButton {
                if freeformButtonMacOSKeyEvents.count < 20 {
                    freeformButtonMacOSKeyEvents.append(sample)
                }
                return event.type == .systemDefined ? event : nil
            }
            return event
        }

        if step == .captureStandardButtons,
           let index = buttonRecords.firstIndex(where: { $0.id == activeButtonID && $0.slot != nil }) {
            if buttonRecords[index].macOSKeyEvents.count < 20 {
                buttonRecords[index].macOSKeyEvents.append(sample)
                buttonRecords[index].status = .captured
            }
            return event.type == .systemDefined ? event : nil
        }
        return event
    }

    private func buildMacOSKeySample(from event: NSEvent) -> NewRemoteProbeMacOSKeyEvent? {
        let startUptime = step == .captureVoice ? voiceCaptureStartUptime : buttonCaptureStartUptime
        let elapsed = elapsedMs(since: startUptime)

        if event.type == .systemDefined {
            guard event.subtype.rawValue == 8 else { return nil }
            let data1 = event.data1
            let keyType = (data1 & 0xFFFF0000) >> 16
            let keyFlags = data1 & 0x0000FFFF
            let rawState = (keyFlags & 0xFF00) >> 8
            let stateName = rawState == 0x0A ? "down" : (rawState == 0x0B ? "up" : String(format: "0x%02X", rawState))
            return NewRemoteProbeMacOSKeyEvent(
                elapsedMilliseconds: elapsed,
                kind: "systemDefined",
                keyCode: nil,
                keyName: Self.nxKeyTypeName(keyType),
                characters: nil,
                modifiersHex: nil,
                nxKeyType: keyType,
                nxKeyState: stateName
            )
        }

        let kind: String = switch event.type {
        case .keyDown: "keyDown"
        case .keyUp: "keyUp"
        case .flagsChanged: "flagsChanged"
        default: "other"
        }
        let keyCode = Int(event.keyCode)
        let chars = event.type == .flagsChanged ? nil : event.charactersIgnoringModifiers
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue
        let modsHex = mods == 0 ? nil : String(format: "0x%X", mods)
        return NewRemoteProbeMacOSKeyEvent(
            elapsedMilliseconds: elapsed,
            kind: kind,
            keyCode: keyCode,
            keyName: Self.macOSKeyName(for: keyCode, characters: chars),
            characters: chars,
            modifiersHex: modsHex,
            nxKeyType: nil,
            nxKeyState: nil
        )
    }

    func selectButtonID(_ id: String) {
        activeButtonID = id
        buttonCaptureStartUptime = ProcessInfo.processInfo.systemUptime
    }

    func beginFreeformButtonCapture() {
        isCapturingFreeformButton = true
        freeformButtonLabel = ""
        freeformButtonEvents.removeAll()
        freeformButtonMacOSKeyEvents.removeAll()
        freeformButtonBTLEEvents.removeAll()
        buttonCaptureStartUptime = ProcessInfo.processInfo.systemUptime
    }

    func clearFreeformButtonCapture() {
        freeformButtonEvents.removeAll()
        freeformButtonMacOSKeyEvents.removeAll()
        freeformButtonBTLEEvents.removeAll()
        buttonCaptureStartUptime = ProcessInfo.processInfo.systemUptime
    }

    func commitFreeformButtonAndPrepareNext() {
        let trimmed = freeformButtonLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let customID = "custom-\(UUID().uuidString.prefix(8))"
        let hasEvents = freeformButtonEvents.contains(where: \.shouldMarkButtonCaptured) ||
            !freeformButtonMacOSKeyEvents.isEmpty ||
            freeformButtonBTLEEvents.contains(where: \.shouldMarkButtonCaptured)
        let record = NewRemoteProbeButtonRecord(
            customID: customID,
            customLabel: trimmed,
            status: hasEvents ? .captured : .noIOHIDEvent,
            events: freeformButtonEvents,
            macOSKeyEvents: freeformButtonMacOSKeyEvents,
            btleServerEvents: freeformButtonBTLEEvents
        )
        buttonRecords.append(record)
        log("BUTTON recorded custom=\(record.logIdentifier) hid_events=\(record.events.count) macos_key_events=\(record.macOSKeyEvents.count) btle_log_events=\(record.btleServerEvents.count)")
        isCapturingFreeformButton = false
        freeformButtonLabel = ""
        freeformButtonEvents.removeAll()
        freeformButtonMacOSKeyEvents.removeAll()
        freeformButtonBTLEEvents.removeAll()
        buttonCaptureStartUptime = ProcessInfo.processInfo.systemUptime
    }

    func cancelFreeformButtonCapture() {
        isCapturingFreeformButton = false
        freeformButtonLabel = ""
        freeformButtonEvents.removeAll()
        freeformButtonMacOSKeyEvents.removeAll()
        freeformButtonBTLEEvents.removeAll()
    }

    func removeCustomButton(id: String) {
        guard let index = buttonRecords.firstIndex(where: { $0.id == id && $0.slot == nil }) else { return }
        buttonRecords.remove(at: index)
        if activeButtonID == id, let firstStandard = standardButtonRecords.first {
            selectButtonID(firstStandard.id)
        }
    }

    func markActiveButtonNoIOHIDEvent() {
        guard let index = buttonRecords.firstIndex(where: { $0.id == activeButtonID }) else { return }
        buttonRecords[index].status = .noIOHIDEvent
        log("BUTTON id=\(buttonRecords[index].logIdentifier) marked=no_iohid_event")
        advanceToNextPendingStandardButton()
    }

    func markActiveButtonNotPresent() {
        guard let index = buttonRecords.firstIndex(where: { $0.id == activeButtonID }) else { return }
        buttonRecords[index].status = .notPresent
        advanceToNextPendingStandardButton()
    }

    func clearActiveButton() {
        guard let index = buttonRecords.firstIndex(where: { $0.id == activeButtonID }) else { return }
        buttonRecords[index].status = .pending
        buttonRecords[index].events.removeAll()
        buttonRecords[index].macOSKeyEvents.removeAll()
        buttonRecords[index].btleServerEvents.removeAll()
        buttonCaptureStartUptime = ProcessInfo.processInfo.systemUptime
    }

    func advanceToNextPendingStandardButton() {
        let standards = standardButtonRecords
        guard !standards.isEmpty else { return }
        let currentIdx = standards.firstIndex(where: { $0.id == activeButtonID }) ?? -1
        for offset in 1...standards.count {
            let nextRecord = standards[(currentIdx + offset) % standards.count]
            if nextRecord.status == .pending {
                selectButtonID(nextRecord.id)
                return
            }
        }
    }

    func handleHIDInputReport(reportID: Int, data: Data) {
        let hex = data.map { String(format: "%02X", $0) }.joined(separator: " ")
        if step == .captureVoice, let mode = activeVoiceTestMode {
            let sample = NewRemoteProbeHIDEventSample(
                elapsedMilliseconds: elapsedMs(since: voiceCaptureStartUptime),
                kind: "report",
                reportID: reportID,
                byteCount: data.count,
                rawHex: hex,
                usagePage: nil,
                usage: nil,
                integerValue: nil
            )
            appendVoiceHIDEvent(sample, for: mode)
            return
        }

        guard step == .captureStandardButtons || step == .captureCustomButtons else { return }

        let sample = NewRemoteProbeHIDEventSample(
            elapsedMilliseconds: elapsedMs(since: buttonCaptureStartUptime),
            kind: "report",
            reportID: reportID,
            byteCount: data.count,
            rawHex: hex,
            usagePage: nil,
            usage: nil,
            integerValue: nil
        )

        if step == .captureCustomButtons {
            if isCapturingFreeformButton, freeformButtonEvents.count < 20 {
                freeformButtonEvents.append(sample)
            }
            return
        }

        guard let index = buttonRecords.firstIndex(where: { $0.id == activeButtonID && $0.slot != nil }) else { return }
        if buttonRecords[index].events.count < 20 {
            buttonRecords[index].events.append(sample)
            if sample.shouldMarkButtonCaptured {
                buttonRecords[index].status = .captured
            }
        }
    }

    func handleHIDInputValue(reportID: Int, usagePage: Int, usage: Int, integerValue: Int) {
        if step == .captureVoice, let mode = activeVoiceTestMode {
            let sample = NewRemoteProbeHIDEventSample(
                elapsedMilliseconds: elapsedMs(since: voiceCaptureStartUptime),
                kind: "value",
                reportID: reportID,
                byteCount: nil,
                rawHex: nil,
                usagePage: usagePage,
                usage: usage,
                integerValue: integerValue
            )
            appendVoiceHIDEvent(sample, for: mode)
            return
        }

        guard step == .captureStandardButtons || step == .captureCustomButtons else { return }

        let sample = NewRemoteProbeHIDEventSample(
            elapsedMilliseconds: elapsedMs(since: buttonCaptureStartUptime),
            kind: "value",
            reportID: reportID,
            byteCount: nil,
            rawHex: nil,
            usagePage: usagePage,
            usage: usage,
            integerValue: integerValue
        )

        if step == .captureCustomButtons {
            if isCapturingFreeformButton, freeformButtonEvents.count < 20 {
                freeformButtonEvents.append(sample)
            }
            return
        }

        guard let index = buttonRecords.firstIndex(where: { $0.id == activeButtonID && $0.slot != nil }) else { return }
        if buttonRecords[index].events.count < 20 {
            buttonRecords[index].events.append(sample)
            if sample.shouldMarkButtonCaptured {
                buttonRecords[index].status = .captured
            }
        }
    }

    // MARK: - Step 4: Voice Trigger Mode Detection (Tap / Hold / Host-Initiated MIC_OPEN)

    func startVoiceCapture(mode: NewRemoteProbeVoiceTestMode) {
        if activeVoiceTestMode != nil {
            stopVoiceCapture()
        }
        voiceMicOpenDelayTask?.cancel()
        voiceMicOpenDelayTask = nil
        voiceMicOpenFallbackTask?.cancel()
        voiceMicOpenFallbackTask = nil
        pendingHostMicOpenAfterReconnect = false
        voiceCaptureStartUptime = ProcessInfo.processInfo.systemUptime
        activeVoiceSessionID = 0
        activeVoiceTestMode = mode

        switch mode {
        case .tapMode:
            tapVoiceAttempt = NewRemoteProbeVoiceModeAttempt(mode: .tapMode, tested: true)
        case .holdMode:
            holdVoiceAttempt = NewRemoteProbeVoiceModeAttempt(mode: .holdMode, tested: true)
        case .hostInitiatedMicOpen:
            hostInitiatedVoiceAttempt = NewRemoteProbeVoiceModeAttempt(mode: .hostInitiatedMicOpen, tested: true)
        }
        log("VOICE trace started mode=\(mode.rawValue)")

        guard let peripheral = connectedPeripheral else {
            log("VOICE trace running without active BLE connection")
            return
        }

        guard peripheral.state == .connected else {
            log("VOICE trace waiting for BLE reconnect")
            if mode == .hostInitiatedMicOpen {
                pendingHostMicOpenAfterReconnect = true
            }
            if peripheral.state != .connecting, centralManager?.state == .poweredOn {
                centralManager?.connect(peripheral, options: nil)
            }
            return
        }

        let awaitingATVVNotify = subscribeVoiceCharacteristics(on: peripheral)
        if mode == .hostInitiatedMicOpen {
            if awaitingATVVNotify {
                scheduleHostMicOpenAfterSubscriptionsOrCaps(on: peripheral, waitMs: 350)
            } else {
                sendPrimaryHostMicOpenAndScheduleFallbacks(on: peripheral)
            }
        }
    }

    private var areATVVNotificationsReady: Bool {
        let audioReady = atvvAudioCharacteristic?.isNotifying ?? true
        let controlReady = atvvControlCharacteristic?.isNotifying ?? true
        return audioReady && controlReady
    }

    private func subscribeVoiceCharacteristics(on peripheral: CBPeripheral) -> Bool {
        var awaitingATVVNotify = false
        if let audio = atvvAudioCharacteristic, !audio.isNotifying {
            peripheral.setNotifyValue(true, for: audio)
            awaitingATVVNotify = true
        }
        if let control = atvvControlCharacteristic, !control.isNotifying {
            peripheral.setNotifyValue(true, for: control)
            awaitingATVVNotify = true
        }

        let standardSkip: Set<String> = ["1800", "1801", "180A", "180F", "1812"]
        let atvvNotifyUUIDs: Set<String> = [
            ATVVProtocol.audioUUID.uppercased(),
            ATVVProtocol.controlUUID.uppercased(),
        ]
        for service in peripheral.services ?? [] {
            guard !standardSkip.contains(service.uuid.uuidString.uppercased()) else { continue }
            for characteristic in service.characteristics ?? [] {
                let uuid = characteristic.uuid.uuidString.uppercased()
                guard !atvvNotifyUUIDs.contains(uuid),
                      characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate),
                      !characteristic.isNotifying
                else { continue }
                peripheral.setNotifyValue(true, for: characteristic)
            }
        }
        return awaitingATVVNotify
    }

    private func scheduleHostMicOpenAfterSubscriptionsOrCaps(on peripheral: CBPeripheral, waitMs: Int) {
        let peripheralID = peripheral.identifier
        voiceMicOpenDelayTask?.cancel()
        voiceMicOpenDelayTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(waitMs))
            } catch {
                return
            }
            guard let self,
                  let currentPeripheral = self.connectedPeripheral,
                  currentPeripheral.identifier == peripheralID
            else { return }
            self.voiceMicOpenDelayTask = nil
            self.pendingHostMicOpenAfterReconnect = false
            self.sendPrimaryHostMicOpenAndScheduleFallbacks(on: currentPeripheral)
        }
    }

    private func sendPrimaryHostMicOpenAndScheduleFallbacks(on peripheral: CBPeripheral) {
        guard activeVoiceTestMode == .hostInitiatedMicOpen,
              !hostInitiatedVoiceAttempt.hostSentMicOpen,
              peripheral.state == .connected,
              let tx = atvvTransmitCharacteristic
        else { return }

        let version = parsedATVVCapabilities?.version ?? 0x0100
        let codec = parsedATVVCapabilities?.selectedCodec ?? 0x02
        let openCmd = ATVVProtocol.microphoneOpen(version: version, codec: codec)
        let writeType: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.writeValue(openCmd, for: tx, type: writeType)
        hostInitiatedVoiceAttempt.hostSentMicOpen = true
        hostInitiatedVoiceAttempt.hostMicOpenTrigger = "host_initiated_directly"
        recordVoiceControlPacket(
            direction: "tx",
            uuid: tx.uuid.uuidString.uppercased(),
            data: openCmd,
            for: .hostInitiatedMicOpen
        )
        let openHex = openCmd.map { String(format: "%02X", $0) }.joined(separator: " ")
        log("VOICE host_initiated sent MIC_OPEN version=\(String(format: "0x%04X", version)) hex=\(openHex)")

        let peripheralID = peripheral.identifier
        let candidates = NewRemoteProbeVoiceMicOpenProbe.fallbackCandidates(
            version: version,
            codec: codec,
            primaryPayload: openCmd
        )
        voiceMicOpenFallbackTask?.cancel()
        voiceMicOpenFallbackTask = Task { @MainActor [weak self] in
            for candidate in candidates {
                do {
                    try await Task.sleep(for: .milliseconds(1_200))
                } catch {
                    return
                }
                guard let self,
                      !Task.isCancelled,
                      self.activeVoiceTestMode == .hostInitiatedMicOpen,
                      let currentPeripheral = self.connectedPeripheral,
                      currentPeripheral.identifier == peripheralID,
                      currentPeripheral.state == .connected,
                      self.hostInitiatedVoiceAttempt.audioStreamStats.packetCount == 0,
                      self.hostInitiatedVoiceAttempt.observedSessionIDs.isEmpty,
                      let currentTx = self.atvvTransmitCharacteristic
                else { return }

                let fallbackWriteType: CBCharacteristicWriteType = currentTx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
                currentPeripheral.writeValue(candidate.payload, for: currentTx, type: fallbackWriteType)
                self.recordVoiceControlPacket(
                    direction: "tx",
                    uuid: currentTx.uuid.uuidString.uppercased(),
                    data: candidate.payload,
                    for: .hostInitiatedMicOpen
                )
                let hex = candidate.payload.map { String(format: "%02X", $0) }.joined(separator: " ")
                self.log("VOICE host_initiated fallback MIC_OPEN variant=\(candidate.label) hex=\(hex)")
            }
        }
    }

    func stopVoiceCapture() {
        voiceMicOpenDelayTask?.cancel()
        voiceMicOpenDelayTask = nil
        voiceMicOpenFallbackTask?.cancel()
        voiceMicOpenFallbackTask = nil
        pendingHostMicOpenAfterReconnect = false
        guard let mode = activeVoiceTestMode else { return }
        let currentAttempt: NewRemoteProbeVoiceModeAttempt = switch mode {
        case .tapMode: tapVoiceAttempt
        case .holdMode: holdVoiceAttempt
        case .hostInitiatedMicOpen: hostInitiatedVoiceAttempt
        }
        if currentAttempt.shouldSendMicrophoneClose,
           let peripheral = connectedPeripheral, peripheral.state == .connected,
           let tx = atvvTransmitCharacteristic {
            let version = parsedATVVCapabilities?.version ?? 0x0100
            let closeSessionID = currentAttempt.latestObservedSessionID ?? activeVoiceSessionID
            let closeCmd = ATVVProtocol.microphoneClose(version: version, sessionID: closeSessionID)
            let writeType: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
            peripheral.writeValue(closeCmd, for: tx, type: writeType)
            recordVoiceControlPacket(direction: "tx", uuid: tx.uuid.uuidString.uppercased(), data: closeCmd, for: mode)
        }
        activeVoiceSessionID = 0

        switch mode {
        case .tapMode:
            tapVoiceAttempt.evaluateResult()
            log("VOICE trace stopped mode=tap_mode result=\(tapVoiceAttempt.result.rawValue) audio_packets=\(tapVoiceAttempt.audioStreamStats.packetCount)")
        case .holdMode:
            holdVoiceAttempt.evaluateResult()
            log("VOICE trace stopped mode=hold_mode result=\(holdVoiceAttempt.result.rawValue) audio_packets=\(holdVoiceAttempt.audioStreamStats.packetCount)")
        case .hostInitiatedMicOpen:
            hostInitiatedVoiceAttempt.evaluateResult()
            log("VOICE trace stopped mode=host_initiated_mic_open result=\(hostInitiatedVoiceAttempt.result.rawValue) audio_packets=\(hostInitiatedVoiceAttempt.audioStreamStats.packetCount)")
        }
        activeVoiceTestMode = nil
    }

    // MARK: - Step 5: Report Generation

    func buildReport() -> NewRemoteProbeReport {
        let appVersion = (Bundle.main.object(forInfoDictionaryKey: "BuddyReleaseVersion") as? String) ??
            (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ??
            "unknown"
        let appBuild = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "unknown"
        return NewRemoteProbeReport(
            generatedAt: Date(),
            appVersion: appVersion,
            appBuild: appBuild,
            macOSVersion: FirstUseDiagnosticSnapshot.systemVersion,
            macOSBuild: FirstUseDiagnosticSnapshot.systemBuild,
            architecture: FirstUseDiagnosticSnapshot.architecture,
            userBrandName: userBrandName,
            userModelLabel: userModelLabel,
            userNotes: userNotes,
            bleMetadata: bleMetadata,
            gattServices: gattServices,
            atvv: atvvSummary,
            hidCandidate: selectedHIDCandidate,
            btleLogCaptureEnabled: btleLogCaptureEnabled,
            btleLogProfileStatus: btleLogProfileStatus.rawValue,
            btleLogRedactedObserved: btleLogRedactedObserved,
            buttonRecords: buttonRecords,
            tapVoiceAttempt: tapVoiceAttempt,
            holdVoiceAttempt: holdVoiceAttempt,
            hostInitiatedVoiceAttempt: hostInitiatedVoiceAttempt,
            probeLogLines: probeLogLines
        )
    }

    func rebuildRenderedReport() {
        renderedReportText = buildReport().renderedLogText()
    }

    // MARK: - Helpers

    private func appendVoiceHIDEvent(_ sample: NewRemoteProbeHIDEventSample, for mode: NewRemoteProbeVoiceTestMode) {
        switch mode {
        case .tapMode:
            if tapVoiceAttempt.hidEvents.count < 40 { tapVoiceAttempt.hidEvents.append(sample) }
        case .holdMode:
            if holdVoiceAttempt.hidEvents.count < 40 { holdVoiceAttempt.hidEvents.append(sample) }
        case .hostInitiatedMicOpen:
            if hostInitiatedVoiceAttempt.hidEvents.count < 40 { hostInitiatedVoiceAttempt.hidEvents.append(sample) }
        }
    }

    private func appendVoiceMacOSKeyEvent(_ sample: NewRemoteProbeMacOSKeyEvent, for mode: NewRemoteProbeVoiceTestMode) {
        switch mode {
        case .tapMode:
            if tapVoiceAttempt.macOSKeyEvents.count < 20 { tapVoiceAttempt.macOSKeyEvents.append(sample) }
        case .holdMode:
            if holdVoiceAttempt.macOSKeyEvents.count < 20 { holdVoiceAttempt.macOSKeyEvents.append(sample) }
        case .hostInitiatedMicOpen:
            if hostInitiatedVoiceAttempt.macOSKeyEvents.count < 20 { hostInitiatedVoiceAttempt.macOSKeyEvents.append(sample) }
        }
    }

    private func recordVoiceControlPacket(
        direction: String,
        uuid: String,
        data: Data,
        for mode: NewRemoteProbeVoiceTestMode
    ) {
        let hex = data.map { String(format: "%02X", $0) }.joined(separator: " ")
        let event = NewRemoteProbeVoicePacketEvent(
            elapsedMilliseconds: elapsedMs(since: voiceCaptureStartUptime),
            direction: direction,
            characteristicUUID: uuid,
            byteCount: data.count,
            payloadHex: hex
        )
        switch mode {
        case .tapMode:
            if tapVoiceAttempt.controlEvents.count < 80 { tapVoiceAttempt.controlEvents.append(event) }
        case .holdMode:
            if holdVoiceAttempt.controlEvents.count < 80 { holdVoiceAttempt.controlEvents.append(event) }
        case .hostInitiatedMicOpen:
            if hostInitiatedVoiceAttempt.controlEvents.count < 80 { hostInitiatedVoiceAttempt.controlEvents.append(event) }
        }
    }

    private func recordVoiceControlFrameMetadata(_ data: Data, for mode: NewRemoteProbeVoiceTestMode) {
        let bytes = Array(data)
        if bytes.first == 0x04, bytes.count >= 4 {
            activeVoiceSessionID = bytes[3]
        }
        switch mode {
        case .tapMode:
            tapVoiceAttempt.recordObservedControlFrame(data)
        case .holdMode:
            holdVoiceAttempt.recordObservedControlFrame(data)
        case .hostInitiatedMicOpen:
            hostInitiatedVoiceAttempt.recordObservedControlFrame(data)
        }
    }

    private func markHostSentMicOpen(trigger: String, for mode: NewRemoteProbeVoiceTestMode) {
        switch mode {
        case .tapMode:
            tapVoiceAttempt.hostSentMicOpen = true
            tapVoiceAttempt.hostMicOpenTrigger = trigger
        case .holdMode:
            holdVoiceAttempt.hostSentMicOpen = true
            holdVoiceAttempt.hostMicOpenTrigger = trigger
        case .hostInitiatedMicOpen:
            hostInitiatedVoiceAttempt.hostSentMicOpen = true
            hostInitiatedVoiceAttempt.hostMicOpenTrigger = trigger
        }
    }

    private func recordRedactedVoiceNotification(
        uuid: String,
        byteCount: Int,
        classification: NewRemoteProbeVoiceNotificationClassification,
        for mode: NewRemoteProbeVoiceTestMode
    ) {
        let event = NewRemoteProbeVoicePacketEvent(
            elapsedMilliseconds: elapsedMs(since: voiceCaptureStartUptime),
            direction: "rx",
            characteristicUUID: uuid,
            byteCount: byteCount,
            payloadHex: nil,
            classification: classification.rawValue
        )
        switch mode {
        case .tapMode:
            if tapVoiceAttempt.controlEvents.count < 80 { tapVoiceAttempt.controlEvents.append(event) }
        case .holdMode:
            if holdVoiceAttempt.controlEvents.count < 80 { holdVoiceAttempt.controlEvents.append(event) }
        case .hostInitiatedMicOpen:
            if hostInitiatedVoiceAttempt.controlEvents.count < 80 { hostInitiatedVoiceAttempt.controlEvents.append(event) }
        }
    }

    private func recordVoiceAudioPacket(uuid: String, data: Data, for mode: NewRemoteProbeVoiceTestMode) {
        let elapsed = elapsedMs(since: voiceCaptureStartUptime)
        switch mode {
        case .tapMode:
            tapVoiceAttempt.audioStreamStats.recordPacket(characteristicUUID: uuid, data: data, elapsedMilliseconds: elapsed)
        case .holdMode:
            holdVoiceAttempt.audioStreamStats.recordPacket(characteristicUUID: uuid, data: data, elapsedMilliseconds: elapsed)
        case .hostInitiatedMicOpen:
            hostInitiatedVoiceAttempt.audioStreamStats.recordPacket(characteristicUUID: uuid, data: data, elapsedMilliseconds: elapsed)
        }
    }

    private func elapsedMs(since startUptime: TimeInterval) -> Int {
        max(0, Int(((ProcessInfo.processInfo.systemUptime - startUptime) * 1_000).rounded()))
    }

    private func log(_ message: String) {
        let ms = elapsedMs(since: sessionStartUptime)
        probeLogLines.append("+\(ms)ms \(message)")
    }

    private func finishBLEProbeIfReady() {
        guard isProbingBluetooth, pendingServiceDiscoveries == 0, pendingCharacteristicReads == 0 else { return }
        if atvvSummary.serviceDetected && atvvSummary.getCapsResponseHex == nil {
            return
        }
        bleProbeTimeoutTask?.cancel()
        bleProbeTimeoutTask = nil
        isProbingBluetooth = false
        bleProbeCompleted = true
        log("BLE probe completed services=\(gattServices.count)")
    }

    private static func propertyNames(for properties: CBCharacteristicProperties) -> [String] {
        var names: [String] = []
        if properties.contains(.read) { names.append("read") }
        if properties.contains(.write) { names.append("write") }
        if properties.contains(.writeWithoutResponse) { names.append("writeNoResp") }
        if properties.contains(.notify) { names.append("notify") }
        if properties.contains(.indicate) { names.append("indicate") }
        return names.isEmpty ? ["none"] : names
    }

    private static func macOSKeyName(for keyCode: Int, characters: String?) -> String {
        switch keyCode {
        case 36: return "Return"
        case 48: return "Tab"
        case 49: return "Space"
        case 51: return "Delete"
        case 53: return "Escape"
        case 76: return "Enter"
        case 115: return "Home"
        case 116: return "PageUp"
        case 117: return "ForwardDelete"
        case 119: return "End"
        case 121: return "PageDown"
        case 123: return "LeftArrow"
        case 124: return "RightArrow"
        case 125: return "DownArrow"
        case 126: return "UpArrow"
        default:
            if let characters, !characters.isEmpty {
                let scalar = characters.unicodeScalars.first!
                if scalar.value >= 0x20 && scalar.value != 0x7F {
                    return characters
                }
            }
            return "Key\(keyCode)"
        }
    }

    private static func nxKeyTypeName(_ keyType: Int) -> String {
        switch keyType {
        case 0: return "VolumeUp"
        case 1: return "VolumeDown"
        case 2: return "BrightnessUp"
        case 3: return "BrightnessDown"
        case 7: return "Mute"
        case 16: return "PlayPause"
        case 17: return "NextTrack"
        case 18: return "PreviousTrack"
        case 19: return "FastForward"
        case 20: return "Rewind"
        default: return "NXKey\(keyType)"
        }
    }
}

// MARK: - CoreBluetooth Delegates

extension NewRemoteProbeController: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.bluetoothState = state
            self.bluetoothAuthorization = CBManager.authorization
            self.log("BLE state=\(state.rawValue)")
            if state == .poweredOn {
                self.refreshBLECandidates()
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        nonisolated(unsafe) let peripheral = peripheral
        Task { @MainActor [weak self] in
            guard let self, peripheral.identifier == self.connectedPeripheral?.identifier else { return }
            self.bleMetadata.maxWriteWithoutResponseBytes = peripheral.maximumWriteValueLength(for: .withoutResponse)
            self.bleMetadata.maxWriteWithResponseBytes = peripheral.maximumWriteValueLength(for: .withResponse)
            if self.bleProbeCompleted {
                self.isReconnectingBLE = true
                self.atvvTransmitCharacteristic = nil
                self.atvvAudioCharacteristic = nil
                self.atvvControlCharacteristic = nil
                self.pendingServiceDiscoveries = 0
                self.log("BLE reconnected mtu_no_resp=\(self.bleMetadata.maxWriteWithoutResponseBytes ?? 0)")
                peripheral.discoverServices(nil)
                return
            }
            self.log("BLE connected mtu_no_resp=\(self.bleMetadata.maxWriteWithoutResponseBytes ?? 0)")
            peripheral.discoverServices(nil)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        let peripheralID = peripheral.identifier
        let errorDescription = error?.localizedDescription ?? "none"
        Task { @MainActor [weak self] in
            guard let self,
                  let peripheral = self.connectedPeripheral,
                  peripheral.identifier == peripheralID else { return }
            self.voiceMicOpenDelayTask?.cancel()
            self.voiceMicOpenDelayTask = nil
            self.voiceMicOpenFallbackTask?.cancel()
            self.voiceMicOpenFallbackTask = nil
            self.isReconnectingBLE = false
            self.log("BLE disconnected reason=\(errorDescription)")
            if self.shouldMaintainBLEConnection,
               self.step != .selectDevice,
               self.step != .reviewAndExport,
               let central = self.centralManager,
               central.state == .poweredOn {
                self.log("BLE auto-reconnect requested")
                central.connect(peripheral, options: nil)
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        let message = error?.localizedDescription ?? "connect_failed"
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.bleProbeError = message
            self.isProbingBluetooth = false
            self.bleProbeCompleted = true
            self.log("BLE connect_failed error=\(message)")
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        nonisolated(unsafe) let peripheral = peripheral
        let errorMessage = error?.localizedDescription
        Task { @MainActor [weak self] in
            guard let self, peripheral.identifier == self.connectedPeripheral?.identifier else { return }
            if let errorMessage {
                self.bleProbeError = errorMessage
                self.isProbingBluetooth = false
                self.bleProbeCompleted = true
                self.log("BLE discover_services_failed error=\(errorMessage)")
                return
            }
            let services = peripheral.services ?? []
            self.pendingServiceDiscoveries = services.count
            self.log("BLE services_discovered count=\(services.count)")
            if services.isEmpty {
                self.finishBLEProbeIfReady()
                return
            }
            for service in services {
                if service.uuid.uuidString.caseInsensitiveCompare(ATVVProtocol.serviceUUID) == .orderedSame {
                    self.atvvSummary.serviceDetected = true
                }
                peripheral.discoverCharacteristics(nil, for: service)
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        nonisolated(unsafe) let peripheral = peripheral
        nonisolated(unsafe) let service = service
        Task { @MainActor [weak self] in
            guard let self, peripheral.identifier == self.connectedPeripheral?.identifier else { return }
            let characteristics = service.characteristics ?? []

            if self.isReconnectingBLE {
                for characteristic in characteristics {
                    let uuid = characteristic.uuid.uuidString.uppercased()
                    if uuid == ATVVProtocol.transmitUUID.uppercased() {
                        self.atvvTransmitCharacteristic = characteristic
                    } else if uuid == ATVVProtocol.audioUUID.uppercased() {
                        self.atvvAudioCharacteristic = characteristic
                    } else if uuid == ATVVProtocol.controlUUID.uppercased() {
                        self.atvvControlCharacteristic = characteristic
                    }
                }
                self.pendingServiceDiscoveries = max(0, self.pendingServiceDiscoveries - 1)
                if self.pendingServiceDiscoveries == 0 {
                    self.isReconnectingBLE = false
                    self.triggerATVVGetCapsIfAvailable(on: peripheral)
                    if self.activeVoiceTestMode != nil {
                        _ = self.subscribeVoiceCharacteristics(on: peripheral)
                        if self.pendingHostMicOpenAfterReconnect, self.activeVoiceTestMode == .hostInitiatedMicOpen {
                            self.scheduleHostMicOpenAfterSubscriptionsOrCaps(on: peripheral, waitMs: 600)
                        }
                    }
                }
                return
            }

            var recordedChars: [NewRemoteProbeGATTCharacteristic] = []

            for characteristic in characteristics {
                let uuid = characteristic.uuid.uuidString.uppercased()
                recordedChars.append(NewRemoteProbeGATTCharacteristic(
                    uuid: uuid,
                    properties: Self.propertyNames(for: characteristic.properties),
                    readValueHex: nil,
                    readValueUTF8: nil
                ))

                if Self.readableDISCharacteristicUUIDs.contains(uuid),
                   characteristic.properties.contains(.read) {
                    self.pendingCharacteristicReads += 1
                    peripheral.readValue(for: characteristic)
                }

                if uuid == ATVVProtocol.transmitUUID.uppercased() {
                    self.atvvTransmitCharacteristic = characteristic
                    self.atvvSummary.transmitCharacteristicFound = true
                } else if uuid == ATVVProtocol.audioUUID.uppercased() {
                    self.atvvAudioCharacteristic = characteristic
                    self.atvvSummary.audioCharacteristicFound = true
                } else if uuid == ATVVProtocol.controlUUID.uppercased() {
                    self.atvvControlCharacteristic = characteristic
                    self.atvvSummary.controlCharacteristicFound = true
                }
            }

            let serviceUUID = service.uuid.uuidString.uppercased()
            self.gattServices.removeAll { $0.uuid == serviceUUID }
            self.gattServices.append(NewRemoteProbeGATTService(uuid: serviceUUID, characteristics: recordedChars))
            self.gattServices.sort { $0.uuid < $1.uuid }

            self.pendingServiceDiscoveries = max(0, self.pendingServiceDiscoveries - 1)
            if self.pendingServiceDiscoveries == 0 {
                self.triggerATVVGetCapsIfAvailable(on: peripheral)
                self.finishBLEProbeIfReady()
            }
        }
    }

    private func triggerATVVGetCapsIfAvailable(on peripheral: CBPeripheral) {
        guard atvvSummary.serviceDetected,
              let tx = atvvTransmitCharacteristic,
              let control = atvvControlCharacteristic
        else { return }

        if !control.isNotifying {
            peripheral.setNotifyValue(true, for: control)
        }
        if let audio = atvvAudioCharacteristic, !audio.isNotifying {
            peripheral.setNotifyValue(true, for: audio)
        }
        let request = ATVVProtocol.getCapabilitiesV10
        atvvSummary.getCapsRequestHex = request.map { String(format: "%02X", $0) }.joined(separator: " ")
        let writeType: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.writeValue(request, for: tx, type: writeType)
        log("ATVV sent GET_CAPS hex=\(atvvSummary.getCapsRequestHex ?? "")")
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        nonisolated(unsafe) let peripheral = peripheral
        nonisolated(unsafe) let characteristic = characteristic
        let data = characteristic.value
        let uuid = characteristic.uuid.uuidString.uppercased()
        let serviceUUID = characteristic.service?.uuid.uuidString.uppercased() ?? ""
        Task { @MainActor [weak self] in
            guard let self, peripheral.identifier == self.connectedPeripheral?.identifier else { return }

            if Self.readableDISCharacteristicUUIDs.contains(uuid) {
                self.pendingCharacteristicReads = max(0, self.pendingCharacteristicReads - 1)
                if let data {
                    self.recordDISValue(uuid: uuid, serviceUUID: serviceUUID, data: data)
                }
                self.finishBLEProbeIfReady()
                return
            }

            guard let data else { return }

            if uuid == ATVVProtocol.controlUUID.uppercased() {
                let hex = data.map { String(format: "%02X", $0) }.joined(separator: " ")
                if data.first == 0x0B {
                    self.atvvSummary.getCapsResponseHex = hex
                    if let caps = ATVVCapabilities.parse(data) {
                        self.parsedATVVCapabilities = caps
                        self.atvvSummary.parsedVersion = "\(caps.version >> 8).\(caps.version & 0xFF)"
                        self.atvvSummary.parsedCodecsHex = String(format: "0x%02X", caps.codecs)
                        self.atvvSummary.parsedInteractionHex = String(format: "0x%02X", caps.interaction)
                        self.atvvSummary.parsedFrameSize = caps.frameSize
                        self.atvvSummary.parsedSampleRateHz = Int(caps.sampleRate)
                    }
                    self.log("ATVV received CAPS_RESP hex=\(hex)")
                    self.finishBLEProbeIfReady()
                    if self.pendingHostMicOpenAfterReconnect,
                       self.activeVoiceTestMode == .hostInitiatedMicOpen {
                        self.pendingHostMicOpenAfterReconnect = false
                        self.voiceMicOpenDelayTask?.cancel()
                        self.voiceMicOpenDelayTask = nil
                        self.sendPrimaryHostMicOpenAndScheduleFallbacks(on: peripheral)
                    }
                }
                if let mode = self.activeVoiceTestMode {
                    if data.first == 0x04 {
                        self.voiceMicOpenFallbackTask?.cancel()
                        self.voiceMicOpenFallbackTask = nil
                    }
                    self.recordVoiceControlPacket(direction: "rx", uuid: uuid, data: data, for: mode)
                    self.recordVoiceControlFrameMetadata(data, for: mode)
                    if mode != .hostInitiatedMicOpen,
                       data.first == 0x08,
                       let tx = self.atvvTransmitCharacteristic,
                       let caps = self.parsedATVVCapabilities {
                        let openCmd = ATVVProtocol.microphoneOpen(version: caps.version, codec: caps.selectedCodec)
                        let writeType: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
                        peripheral.writeValue(openCmd, for: tx, type: writeType)
                        self.markHostSentMicOpen(trigger: "on_0x08_start_search", for: mode)
                        self.recordVoiceControlPacket(direction: "tx", uuid: tx.uuid.uuidString.uppercased(), data: openCmd, for: mode)
                    }
                }
                return
            }

            if uuid == ATVVProtocol.audioUUID.uppercased() {
                if let mode = self.activeVoiceTestMode {
                    self.voiceMicOpenFallbackTask?.cancel()
                    self.voiceMicOpenFallbackTask = nil
                    self.recordVoiceAudioPacket(uuid: uuid, data: data, for: mode)
                }
                return
            }

            if let mode = self.activeVoiceTestMode {
                let classification = NewRemoteProbeVoiceNotificationClassifier.classify(characteristicUUID: uuid)
                switch classification {
                case .atvvAudio:
                    self.voiceMicOpenFallbackTask?.cancel()
                    self.voiceMicOpenFallbackTask = nil
                    self.recordVoiceAudioPacket(uuid: uuid, data: data, for: mode)
                case .atvvControl:
                    if data.first == 0x04 {
                        self.voiceMicOpenFallbackTask?.cancel()
                        self.voiceMicOpenFallbackTask = nil
                    }
                    self.recordVoiceControlPacket(direction: "rx", uuid: uuid, data: data, for: mode)
                    self.recordVoiceControlFrameMetadata(data, for: mode)
                case .unknownCharacteristicNotify:
                    // Never store raw payload bytes from unknown characteristics during voice tests
                    // so short compressed audio frames cannot leak into the exported log.
                    self.recordRedactedVoiceNotification(
                        uuid: uuid,
                        byteCount: data.count,
                        classification: classification,
                        for: mode
                    )
                }
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        nonisolated(unsafe) let peripheral = peripheral
        let uuid = characteristic.uuid.uuidString.uppercased()
        let isNotifying = characteristic.isNotifying
        let errorDescription = error?.localizedDescription
        Task { @MainActor [weak self] in
            guard let self, peripheral.identifier == self.connectedPeripheral?.identifier else { return }
            if let errorDescription {
                self.log("BLE notify_state_failed uuid=\(uuid) error=\(errorDescription)")
            } else if uuid == ATVVProtocol.audioUUID.uppercased() || uuid == ATVVProtocol.controlUUID.uppercased() {
                self.log("BLE notify_state uuid=\(uuid) active=\(isNotifying)")
            }
            if !self.pendingHostMicOpenAfterReconnect,
               self.voiceMicOpenDelayTask != nil,
               self.activeVoiceTestMode == .hostInitiatedMicOpen,
               self.areATVVNotificationsReady {
                self.voiceMicOpenDelayTask?.cancel()
                self.voiceMicOpenDelayTask = nil
                self.sendPrimaryHostMicOpenAndScheduleFallbacks(on: peripheral)
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        nonisolated(unsafe) let peripheral = peripheral
        let uuid = characteristic.uuid.uuidString.uppercased()
        let errorDescription = error?.localizedDescription
        Task { @MainActor [weak self] in
            guard let self, peripheral.identifier == self.connectedPeripheral?.identifier else { return }
            if let errorDescription {
                self.log("BLE write_failed uuid=\(uuid) error=\(errorDescription)")
            }
        }
    }

    private func recordDISValue(uuid: String, serviceUUID: String, data: Data) {
        let hex = data.map { String(format: "%02X", $0) }.joined(separator: " ")
        let utf8 = RemoteDeviceInformation.deviceString(data)

        switch uuid {
        case "2A29": bleMetadata.manufacturerName = utf8
        case "2A24": bleMetadata.modelNumber = utf8
        case "2A26": bleMetadata.firmwareRevision = utf8
        case "2A27": bleMetadata.hardwareRevision = utf8
        case "2A28": bleMetadata.softwareRevision = utf8
        case "2A50":
            bleMetadata.pnpIDRawHex = hex
            if let info = RemoteHIDIdentity.parsePnPInfo(data) {
                bleMetadata.pnpVID = String(format: "%04X", info.identity.vendorID)
                bleMetadata.pnpPID = String(format: "%04X", info.identity.productID)
                bleMetadata.pnpProductVersion = info.productVersion.map { String(format: "0x%04X", $0) }
            }
        case "2A19":
            if let level = data.first {
                bleMetadata.batteryLevelPercent = Int(level)
            }
        default:
            break
        }

        if let sIdx = gattServices.firstIndex(where: { $0.uuid == serviceUUID }),
           let cIdx = gattServices[sIdx].characteristics.firstIndex(where: { $0.uuid == uuid }) {
            let old = gattServices[sIdx].characteristics[cIdx]
            var updatedChars = gattServices[sIdx].characteristics
            updatedChars[cIdx] = NewRemoteProbeGATTCharacteristic(
                uuid: old.uuid,
                properties: old.properties,
                readValueHex: hex,
                readValueUTF8: uuid == "2A50" || uuid == "2A19" ? nil : utf8
            )
            gattServices[sIdx] = NewRemoteProbeGATTService(uuid: serviceUUID, characteristics: updatedChars)
        }
    }
}
