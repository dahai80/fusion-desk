@testable import Runner
import Flutter
import Testing
import UIKit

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
