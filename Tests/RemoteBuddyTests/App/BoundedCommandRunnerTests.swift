import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Bounded command runner")
struct BoundedCommandRunnerTests {
    @Test func inheritedOutputPipeCannotOutliveDeadline() {
        let start = ProcessInfo.processInfo.systemUptime
        let result = BoundedCommandRunner.run(executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "/bin/sleep 1.5 & printf done"], timeout: 0.3)
        #expect(result.timedOut)
        #expect(ProcessInfo.processInfo.systemUptime - start < 1.2)
    }

    @Test func drainsOutputLargerThanPipeCapacity() {
        let result = BoundedCommandRunner.run(executableURL: URL(fileURLWithPath: "/bin/dd"),
            arguments: ["if=/dev/zero", "bs=65536", "count=8"], timeout: 3)
        #expect(!result.timedOut)
        #expect(result.terminationStatus == 0)
        #expect(result.standardOutput == Data(repeating: 0, count: 524_288))
    }

    @Test func oversizedCommandOutputIsRejected() {
        let result = BoundedCommandRunner.run(executableURL: URL(fileURLWithPath: "/bin/dd"),
            arguments: ["if=/dev/zero", "bs=65536", "count=32"], timeout: 3)
        #expect(!result.timedOut)
        #expect(result.terminationStatus == -1)
        #expect(result.standardOutput.isEmpty)
    }

    @Test func runningProcessIsStoppedAtDeadline() {
        let start = ProcessInfo.processInfo.systemUptime
        let result = BoundedCommandRunner.run(executableURL: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["3"], timeout: 0.3)
        #expect(result.timedOut)
        #expect(ProcessInfo.processInfo.systemUptime - start < 1.2)
    }

    @Test func cancellationStopsCommandBeforeItsDeadline() {
        let start = ProcessInfo.processInfo.systemUptime
        let result = BoundedCommandRunner.run(executableURL: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["3"], timeout: 3,
            isCancelled: { ProcessInfo.processInfo.systemUptime - start >= 0.2 })
        #expect(!result.timedOut)
        #expect(result.terminationStatus == -1)
        #expect(result.standardOutput.isEmpty)
        #expect(ProcessInfo.processInfo.systemUptime - start < 1.2)
    }

    @Test func cancelledCommandDoesNotReturnOutput() {
        let result = BoundedCommandRunner.run(executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: ["fixture"], timeout: 1, isCancelled: { true })
        #expect(result.terminationStatus == -1)
        #expect(!result.timedOut)
        #expect(result.standardOutput.isEmpty)
    }
}
