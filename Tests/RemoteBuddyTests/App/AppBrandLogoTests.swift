import AppKit
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("App brand logo")
struct AppBrandLogoTests {
    @Test @MainActor func loadsSquareBrandLogoAsset() throws {
        let brandLogo = AppBrandLogo.image(in: RemoteBuddyResourceBundle.mainOrDevelopment)
        #expect(brandLogo.size.width > 0)
        #expect(brandLogo.size.height > 0)

        let tiffData = try #require(brandLogo.tiffRepresentation)
        let bitmap = try #require(NSBitmapImageRep(data: tiffData))
        let width = bitmap.pixelsWide
        let height = bitmap.pixelsHigh
        #expect(width > 0)
        #expect(width == height)

        let center = try #require(bitmap.colorAt(x: width / 2, y: height / 2))
        #expect(center.alphaComponent > 0.9)
    }

    @Test @MainActor func keepsTransparentCornersForFramelessArtwork() throws {
        let brandLogo = AppBrandLogo.image(in: RemoteBuddyResourceBundle.mainOrDevelopment)
        let tiffData = try #require(brandLogo.tiffRepresentation)
        let bitmap = try #require(NSBitmapImageRep(data: tiffData))
        let width = bitmap.pixelsWide
        let height = bitmap.pixelsHigh

        for (x, y) in [(0, 0), (width - 1, 0), (0, height - 1), (width - 1, height - 1)] {
            let corner = try #require(bitmap.colorAt(x: x, y: y))
            #expect(corner.alphaComponent == 0)
        }
    }

    @Test @MainActor func cachesDefaultBrandLogoAcrossCalls() throws {
        let expected = AppBrandLogo.image(in: RemoteBuddyResourceBundle.mainOrDevelopment)
        let first = AppBrandLogo.image()
        let second = AppBrandLogo.image()
        #expect(first === second)
        #expect(first.size == expected.size)

        let expectedBitmap = try #require(expected.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let actualBitmap = try #require(first.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        #expect(actualBitmap.pixelsWide == expectedBitmap.pixelsWide)
        #expect(actualBitmap.pixelsHigh == expectedBitmap.pixelsHigh)
        let corner = try #require(actualBitmap.colorAt(x: 0, y: 0))
        #expect(corner.alphaComponent == 0)
    }

    @Test @MainActor func clearCacheDropsCachedDefaultBrandLogo() {
        defer { AppBrandLogo.clearCache() }

        let first = AppBrandLogo.image()
        #expect(AppBrandLogo.image() === first)

        AppBrandLogo.clearCache()

        let reloaded = AppBrandLogo.image()
        #expect(reloaded !== first)
        #expect(reloaded.size == first.size)
    }

    @Test @MainActor func fallsBackWhenBrandLogoResourceIsMissing() throws {
        let emptyBundleURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("empty-brand-logo-\(UUID().uuidString).bundle")
        try FileManager.default.createDirectory(at: emptyBundleURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: emptyBundleURL) }

        let emptyBundle = try #require(Bundle(url: emptyBundleURL))
        let fallback = NSImage(size: NSSize(width: 64, height: 64))
        let resolved = AppBrandLogo.image(in: emptyBundle, fallback: { fallback })
        #expect(resolved === fallback)
    }
}
