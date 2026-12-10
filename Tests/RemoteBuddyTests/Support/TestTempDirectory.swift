import Foundation

/// Runs `body` with an isolated temporary directory that is automatically removed on exit.
func withTemporaryTestDirectory<T>(
    prefix: String = "remote-buddy-test",
    create: Bool = true,
    _ body: (URL) throws -> T
) throws -> T {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
    if create {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    defer { try? FileManager.default.removeItem(at: directory) }
    return try body(directory)
}

/// Async variant of `withTemporaryTestDirectory`.
func withTemporaryTestDirectory<T>(
    prefix: String = "remote-buddy-test",
    create: Bool = true,
    _ body: (URL) async throws -> T
) async throws -> T {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
    if create {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    defer { try? FileManager.default.removeItem(at: directory) }
    return try await body(directory)
}
