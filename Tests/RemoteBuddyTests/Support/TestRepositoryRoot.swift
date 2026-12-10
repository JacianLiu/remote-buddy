import Foundation

/// Walks upward from `filePath` to locate the repository root containing `Package.swift`.
func testRepositoryRootURL(filePath: String = #filePath) throws -> URL {
    var current = URL(fileURLWithPath: filePath).deletingLastPathComponent()
    while current.path != "/" {
        if FileManager.default.fileExists(atPath: current.appendingPathComponent("Package.swift").path) {
            return current
        }
        let parent = current.deletingLastPathComponent()
        if parent == current { break }
        current = parent
    }
    throw NSError(
        domain: "TestRepositoryRoot",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Could not locate Package.swift above \(filePath)"]
    )
}
