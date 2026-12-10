import Foundation
import Testing

/// Wait for a MainActor-isolated condition, with a deadline only to bound failures on CI.
@MainActor
func waitForTestCondition(
    _ label: String,
    timeout: Duration = .seconds(5),
    pollInterval: Duration = .milliseconds(5),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () -> Bool
) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while !condition(), clock.now < deadline {
        try await Task.sleep(for: pollInterval)
    }
    try #require(condition(), "Timed out waiting for: \(label)", sourceLocation: sourceLocation)
}

/// Wait for a non-MainActor condition, with a deadline only to bound failures on CI.
func waitForAsyncCondition(
    _ label: String,
    timeout: Duration = .seconds(5),
    pollInterval: Duration = .milliseconds(5),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () -> Bool
) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while !condition(), clock.now < deadline {
        try await Task.sleep(for: pollInterval)
    }
    try #require(condition(), "Timed out waiting for: \(label)", sourceLocation: sourceLocation)
}
