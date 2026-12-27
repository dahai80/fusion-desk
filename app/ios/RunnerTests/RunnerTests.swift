@testable import Runner
import Flutter
import Testing
import UIKit
import CoreVideo
import XCTest
@testable import Runner

struct RunnerTests {

    let releases = "https://github.com/dahai80/fusion-desk/releases"

    @Test func updateHandoffKeepsTheExactIPA() throws {
        let ipa = releases + "/download/v0.4.6/fusion-desk-v0.4.6-ios-arm64-unsigned.ipa"
        let url = try #require(LifecyclePlugin.updateURL(ipa, sideStore: true))
        #expect(url.scheme == "sidestore")
        #expect(url.host == "install")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        #expect(query == [URLQueryItem(name: "url", value: ipa)])
        #expect(LifecyclePlugin.updateURL(ipa, sideStore: false)?.absoluteString == ipa)
        let notes = releases + "/tag/v0.4.6"
        #expect(LifecyclePlugin.updateURL(notes, sideStore: false)?.absoluteString == notes)
        #expect(LifecyclePlugin.updateURL(notes, sideStore: true) == nil)
    }

    @Test func updateHandoffRejectsOtherOriginsAndPackages() {
        for url in [
            "https://github.com/another/repo/releases",
            "sidestore://install?url=https://example.org/test.ipa",
            releases + "/download/v1.0.0/fusion-desk-example.apk",
            releases + "/download/v1.0.0/fusion-desk-example.ipa?target=other",
            releases + "/download/v1.0.0/../../elsewhere.ipa",
        ] {
            #expect(LifecyclePlugin.updateURL(url, sideStore: false) == nil)
            #expect(LifecyclePlugin.updateURL(url, sideStore: true) == nil)
        }
    }

}

private final class TextureRegistryProbe: NSObject, FlutterTextureRegistry {
    var notifications = 0
    var unregistered: Int64?
    func register(_ texture: FlutterTexture) -> Int64 { 17 }
    func textureFrameAvailable(_ textureId: Int64) { notifications += 1 }
    func unregisterTexture(_ textureId: Int64) { unregistered = textureId }
}

final class VideoTextureTests: XCTestCase {
    private func pixelBuffer(_ width: Int) throws -> CVPixelBuffer {
        var frame: CVPixelBuffer?
        let status = CVPixelBufferCreate(nil, width, 16, kCVPixelFormatType_32BGRA, nil, &frame)
        XCTAssertEqual(status, kCVReturnSuccess)
        return try XCTUnwrap(frame)
    }

    @MainActor
    func testOnlyTheFirstReadOfEachFreshPictureIsReported() throws {
        let registry = TextureRegistryProbe()
        let texture = VideoTexture.create(registry: registry, tag: "unit")
        defer { texture.release() }
        var receipts: [Int] = []
        texture.onFirstRead = { receipts.append($0) }
        XCTAssertNil(texture.copyPixelBuffer())
        texture.publish(try pixelBuffer(16), ticket: 1)
        let published = expectation(description: "publish only")
        DispatchQueue.main.async { published.fulfill() }
        wait(for: [published], timeout: 2)
        XCTAssertEqual(registry.notifications, 1)
        XCTAssertTrue(receipts.isEmpty)
        _ = texture.copyPixelBuffer()?.takeRetainedValue()
        _ = texture.copyPixelBuffer()?.takeRetainedValue()
        texture.publish(try pixelBuffer(32), ticket: 3)
        texture.publish(try pixelBuffer(16), ticket: 1)
        let fresh = try XCTUnwrap(texture.copyPixelBuffer()?.takeRetainedValue())
        XCTAssertEqual(CVPixelBufferGetWidth(fresh), 32)
        let read = expectation(description: "raster callbacks")
        DispatchQueue.main.async { read.fulfill() }
        wait(for: [read], timeout: 2)
        XCTAssertEqual(receipts, [1, 3])
    }

    @MainActor
    func testReleaseCancelsQueuedNotifications() throws {
        let registry = TextureRegistryProbe()
        let texture = VideoTexture.create(registry: registry, tag: "unit")
        texture.onFirstRead = { _ in XCTFail("released texture") }
        texture.publish(try pixelBuffer(32), ticket: 1)
        _ = texture.copyPixelBuffer()?.takeRetainedValue()
        texture.release()
        let drained = expectation(description: "main queue")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
        XCTAssertEqual(registry.unregistered, 17)
        XCTAssertEqual(registry.notifications, 0)
        XCTAssertNil(texture.copyPixelBuffer())
    }
}
