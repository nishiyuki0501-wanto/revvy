#if !APP_STORE
import Foundation
import Testing
@testable import IssueShot

private class ReleaseStub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    var version: String { "0.10.0" }
    var status: Int { 200 }

    override func startLoading() {
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://api.github.com/repos/nishiyuki0501-wanto/revvy/releases/latest")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(request.httpBody == nil)
        let payload = """
        {"tag_name":"v\(version)","draft":false,"prerelease":false,
         "assets":[{"name":"Revvy-\(version).dmg","state":"uploaded"}]}
        """
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class NextReleaseStub: ReleaseStub, @unchecked Sendable {
    override var version: String { "1.0.0" }
}

private final class RateLimitedStub: ReleaseStub, @unchecked Sendable {
    override var status: Int { 403 }
}

@MainActor
struct AppUpdatesTests {
    private let suite = "AppUpdatesTests.\(UUID().uuidString)"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    private func checker(_ stub: ReleaseStub.Type = ReleaseStub.self, current: String = "0.9.9") -> AppUpdates {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [stub]
        return AppUpdates(currentVersion: current, defaults: defaults, session: URLSession(configuration: config))
    }

    @Test func onlyAnnouncesNewerVersionsAndRemembersDismissalPerRelease() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let updates = checker()
        await updates.check(automatically: true)
        #expect(updates.noticeVersion == "0.10.0")
        #expect(checker(current: "0.10").availableVersion == nil)
        #expect(checker(current: "0.10.1").availableVersion == nil)
        #expect(checker(current: "?").availableVersion == nil)
        updates.dismissNotice()
        let reloaded = checker(NextReleaseStub.self)
        #expect(reloaded.noticeVersion == nil)
        #expect(reloaded.availableVersion == "0.10.0")
        await reloaded.check(automatically: false)
        #expect(reloaded.noticeVersion == "1.0.0")
    }

    @Test func limitsAutomaticChecksAcrossLaunchesAndKeepsLastResultOnFailure() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date()
        await checker().check(automatically: true, now: now)
        let reloaded = checker(RateLimitedStub.self)
        await reloaded.check(automatically: true, now: now.addingTimeInterval(86_399))
        #expect(!reloaded.checkFailed)
        await reloaded.check(automatically: true, now: now.addingTimeInterval(86_400))
        #expect(reloaded.checkFailed)
        #expect(!reloaded.isChecking)
        #expect(reloaded.noticeVersion == "0.10.0")
    }

    @Test func canDisableAutomaticChecksAndStillCheckManually() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        checker().automaticallyChecks = false
        let updates = checker()
        await updates.check(automatically: true)
        #expect(updates.latestVersion == nil)
        await updates.check(automatically: false)
        #expect(updates.latestVersion == "0.10.0")
    }

    @Test func ignoresUnpublishedVersionsAndIncompleteUploads() throws {
        func version(_ tag: String, draft: Bool = false, prerelease: Bool = false,
                     asset: String = "Revvy-1.2.3.dmg", state: String = "uploaded") throws -> String? {
            let json = """
            {"tag_name":"\(tag)","draft":\(draft),"prerelease":\(prerelease),
             "assets":[{"name":"\(asset)","state":"\(state)"}]}
            """
            return try AppUpdates.releaseVersion(from: Data(json.utf8))
        }
        #expect(try version("1.2.3") == "1.2.3")
        #expect(try version("v1.2.3", draft: true) == nil)
        #expect(try version("v1.2.3", prerelease: true) == nil)
        #expect(try version("v1.2.3", state: "starter") == nil)
        #expect(try version("v1.2.3", asset: "Revvy-1.2.2.dmg") == nil)
        for invalid in ["1.2.3-beta", "1..2", "1.-2.3", "1.2.3.4", "latest"] {
            #expect(try version("v\(invalid)", asset: "Revvy-\(invalid).dmg") == nil)
        }
    }
}
#endif
