import AppKit
import Foundation

enum AppBrandLogo {
    static let resourceName = "AppBrandLogo"

    @MainActor
    private static var cachedImage: NSImage?

    @MainActor
    static func image() -> NSImage {
        if let cachedImage {
            return cachedImage
        }
        let resolved = image(in: RemoteBuddyResourceBundle.mainOrDevelopment)
        cachedImage = resolved
        return resolved
    }

    @MainActor
    static func clearCache() {
        cachedImage = nil
    }

    @MainActor
    static func image(
        in resourceBundle: Bundle,
        fallback: () -> NSImage = {
            NSApplication.shared.applicationIconImage ?? NSImage(size: NSSize(width: 512, height: 512))
        }
    ) -> NSImage {
        guard let url = resourceBundle.url(forResource: resourceName, withExtension: "png"),
              let image = NSImage(contentsOf: url)
        else {
            return fallback()
        }
        return image
    }
}
