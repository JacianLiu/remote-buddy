import AppKit
import Foundation
import SwiftUI
import Testing
@testable import RemoteBuddy

@Suite("Remote mapping illustration alignment")
struct RemoteMappingLayoutTests {
    @Test func xiaomiConnectorsMeetIllustratedButtonCenters() throws {
        // Pixel centers in the 508 × 1030 artwork (the PNG is rendered at 2×).
        let centers: [(RemoteButton, CGPoint)] = [
            (.power, CGPoint(x: 196.09, y: 101.97)),
            (.up, CGPoint(x: 255.02, y: 184.37)),
            (.left, CGPoint(x: 183.90, y: 253.38)),
            (.back, CGPoint(x: 206.25, y: 400.67)),
            (.home, CGPoint(x: 206.25, y: 493.37)),
            (.menu, CGPoint(x: 206.25, y: 586.07)),
            (.right, CGPoint(x: 324.10, y: 253.38)),
            (.ok, CGPoint(x: 255.02, y: 253.38)),
            (.down, CGPoint(x: 255.02, y: 326.51)),
            (.volumeUp, CGPoint(x: 306.83, y: 401.70)),
            (.volumeDown, CGPoint(x: 306.83, y: 494.40)),
            (.tv, CGPoint(x: 306.83, y: 586.07)),
        ]
        let xiaomiLayout = XiaomiRemoteDescriptor.mappingLayout
        let g9n9nLayout = ChromecastG9N9NDescriptor.mappingLayout
        let gy3leLayout = GoogleStreamerGY3LEDescriptor.mappingLayout
        let t1Layout = T1RemoteDescriptor.mappingLayout
        #expect(xiaomiLayout.placements.count == centers.count)
        for width: CGFloat in [860, 1000, 1400] {
            let origin = CGPoint(
                x: (width - xiaomiLayout.remoteSize.width) / 2,
                y: (xiaomiLayout.canvasHeight - xiaomiLayout.remoteSize.height) / 2
            )
            let scale = xiaomiLayout.remoteSize.width / 508
            for (button, center) in centers {
                let placement = try #require(xiaomiLayout.placements.first { $0.button == button })
                let point = RemoteMappingLayout.remotePoint(for: placement.anchor, canvasWidth: width)
                #expect(abs(point.x - (origin.x + center.x * scale)) < 0.01)
                #expect(abs(point.y - (origin.y + center.y * scale)) < 0.01)
            }
            let voice = RemoteMappingLayout.remotePoint(for: xiaomiLayout.voiceAnchor, canvasWidth: width)
            #expect(abs(voice.x - (origin.x + 320.04 * scale)) < 0.01)
            #expect(abs(voice.y - (origin.y + 101.97 * scale)) < 0.01)
        }
    }

    @Test func xiaomiRenderedAspectRatioMatchesTheActualArtwork() throws {
        let xiaomiLayout = XiaomiRemoteDescriptor.mappingLayout
        let url = try #require(RemoteBuddyResourceBundle.mainOrDevelopment.url(
            forResource: "BuddyRemoteIllustration", withExtension: "png"))
        let bitmap = try #require(NSBitmapImageRep(data: Data(contentsOf: url)))
        let imageRatio = Double(bitmap.pixelsHigh) / Double(bitmap.pixelsWide)
        let layoutRatio = xiaomiLayout.remoteSize.height / xiaomiLayout.remoteSize.width
        #expect(abs(imageRatio - layoutRatio) < 0.0001)
        #expect(xiaomiLayout.remoteSize.height < xiaomiLayout.canvasHeight)
    }

    @Test func chromecastAnchorsRemainNormalizedToItsOwnIllustration() {
        let g9n9nLayout = ChromecastG9N9NDescriptor.mappingLayout
        for anchor in g9n9nLayout.placements.map(\.anchor) + [g9n9nLayout.voiceAnchor] {
            let point = RemoteMappingLayout.remotePoint(
                for: anchor,
                canvasWidth: 1000,
                remoteSize: g9n9nLayout.remoteSize,
                canvasHeight: g9n9nLayout.canvasHeight
            )
            #expect(abs(point.x - (420 + anchor.x * 160)) < 0.01)
            #expect(abs(point.y - (85 + anchor.y * 480)) < 0.01)
        }
    }

    @Test func t1RenderedAspectRatioAndAnchorsMatchFrontIllustrationWithoutOverlap() throws {
        let t1Layout = T1RemoteDescriptor.mappingLayout
        let url = try #require(RemoteBuddyResourceBundle.mainOrDevelopment.url(
            forResource: "T1RemoteIllustration", withExtension: "png"))
        let bitmap = try #require(NSBitmapImageRep(data: Data(contentsOf: url)))
        let imageRatio = Double(bitmap.pixelsHigh) / Double(bitmap.pixelsWide)
        let layoutRatio = t1Layout.remoteSize.height / t1Layout.remoteSize.width
        #expect(abs(imageRatio - layoutRatio) < 0.0001)
        #expect(t1Layout.remoteSize.height < t1Layout.canvasHeight)
        #expect(t1Layout.placements.count == 7)
        #expect(Set(t1Layout.placements.map(\.button)).count == 7)

        for anchor in t1Layout.placements.map(\.anchor) + [t1Layout.voiceAnchor] {
            let point = RemoteMappingLayout.remotePoint(
                for: anchor,
                canvasWidth: 1000,
                remoteSize: t1Layout.remoteSize,
                canvasHeight: t1Layout.canvasHeight
            )
            let originX = (1000 - t1Layout.remoteSize.width) / 2
            let originY = (t1Layout.canvasHeight - t1Layout.remoteSize.height) / 2
            #expect(abs(point.x - (originX + anchor.x * t1Layout.remoteSize.width)) < 0.01)
            #expect(abs(point.y - (originY + anchor.y * t1Layout.remoteSize.height)) < 0.01)
        }

        let leftYs = t1Layout.placements.filter { $0.side == .left }.map(\.targetY).sorted()
        for pair in zip(leftYs, leftYs.dropFirst()) {
            #expect((pair.1 - pair.0) * t1Layout.canvasHeight > 72)
        }
        let rightYs = (t1Layout.placements.filter { $0.side == .right }.map(\.targetY)
            + [t1Layout.voiceTargetY]).sorted()
        for pair in zip(rightYs, rightYs.dropFirst()) {
            #expect((pair.1 - pair.0) * t1Layout.canvasHeight > 72)
        }
    }

    @Test func g9n9nPlacementsGroupDPadLeftAndSideVolumeRightTopToBottom() {
        let g9n9nLayout = ChromecastG9N9NDescriptor.mappingLayout
        let left = g9n9nLayout.placements.filter { $0.side == .left }
        let right = g9n9nLayout.placements.filter { $0.side == .right }
        #expect(left.map(\.button) == [.up, .left, .ok, .down, .back, .home, .youtube, .power])
        #expect(right.map(\.button) == [.right, .volumeUp, .volumeDown, .mute, .netflix, .input])

        for pair in zip(left.map(\.targetY), left.map(\.targetY).dropFirst()) {
            #expect(pair.1 > pair.0)
        }
        for pair in zip(right.map(\.targetY), right.map(\.targetY).dropFirst()) {
            #expect(pair.1 > pair.0)
        }
    }

    @Test func gy3leRenderedAspectRatioAndAnchorsMatchIllustrationWithoutOverlap() throws {
        let gy3leLayout = GoogleStreamerGY3LEDescriptor.mappingLayout
        let url = try #require(RemoteBuddyResourceBundle.mainOrDevelopment.url(
            forResource: "GoogleStreamerGY3LEIllustration", withExtension: "png"))
        let bitmap = try #require(NSBitmapImageRep(data: Data(contentsOf: url)))
        let imageRatio = Double(bitmap.pixelsHigh) / Double(bitmap.pixelsWide)
        let layoutRatio = gy3leLayout.remoteSize.height / gy3leLayout.remoteSize.width
        #expect(abs(imageRatio - layoutRatio) < 0.001)
        #expect(gy3leLayout.remoteSize.height < gy3leLayout.canvasHeight)
        #expect(gy3leLayout.placements.count == 14)
        #expect(Set(gy3leLayout.placements.map(\.button)).count == 14)
        #expect(gy3leLayout.voiceSide == .left)

        let left = gy3leLayout.placements.filter { $0.side == .left }
        let right = gy3leLayout.placements.filter { $0.side == .right }
        #expect(left.map(\.button) == [.up, .left, .ok, .back, .mute, .youtube, .power])
        #expect(right.map(\.button) == [.right, .down, .home, .volumeUp, .volumeDown, .netflix, .star])

        let leftYs = (left.map(\.targetY) + [gy3leLayout.voiceTargetY]).sorted()
        for pair in zip(leftYs, leftYs.dropFirst()) {
            #expect((pair.1 - pair.0) * gy3leLayout.canvasHeight > 72)
        }
        let rightYs = right.map(\.targetY).sorted()
        for pair in zip(rightYs, rightYs.dropFirst()) {
            #expect((pair.1 - pair.0) * gy3leLayout.canvasHeight > 72)
        }
    }
}
