#if !APP_STORE
import Foundation
import Observation

/// 直接配布版だけで使う。GitHub 連携のトークンやリポジトリ選択には依存しない。
@MainActor
@Observable
final class AppUpdates {
    private static let repository = "nishiyuki0501-wanto/revvy"
    static let releasesURL = URL(string: "https://github.com/\(repository)/releases/latest")!

    private enum Key {
        static let automatic = "updates.automatic"
        static let lastCheck = "updates.lastCheck"
        static let latest = "updates.latest"
        static let dismissed = "updates.dismissed"
    }

    let currentVersion: String
    private let defaults: UserDefaults
    private let session: URLSession
    private var dismissedVersion: String?
    private(set) var latestVersion: String?
    private(set) var isChecking = false
    private(set) var checkFailed = false
    var automaticallyChecks: Bool {
        didSet { defaults.set(automaticallyChecks, forKey: Key.automatic) }
    }

    init(
        currentVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
        defaults: UserDefaults = .standard,
        session: URLSession = URLSession(configuration: .ephemeral)
    ) {
        self.currentVersion = currentVersion
        self.defaults = defaults
        self.session = session
        automaticallyChecks = defaults.object(forKey: Key.automatic) as? Bool ?? true
        latestVersion = defaults.string(forKey: Key.latest)
        dismissedVersion = defaults.string(forKey: Key.dismissed)
    }

    var availableVersion: String? {
        guard let latestVersion, let installed = Self.components(currentVersion),
              let latest = Self.components(latestVersion), installed.lexicographicallyPrecedes(latest) else { return nil }
        return latestVersion
    }

    /// 閉じたバージョンも設定とメニューバーからは開ける。
    var noticeVersion: String? { availableVersion == dismissedVersion ? nil : availableVersion }

    func dismissNotice() {
        dismissedVersion = availableVersion
        defaults.set(dismissedVersion, forKey: Key.dismissed)
    }

    func check(automatically: Bool, now: Date = Date()) async {
        guard !isChecking else { return }
        if automatically {
            guard automaticallyChecks else { return }
            if let last = defaults.object(forKey: Key.lastCheck) as? Date,
               (0..<(24 * 60 * 60)).contains(now.timeIntervalSince(last)) { return }
        }
        isChecking = true
        checkFailed = false
        defaults.set(now, forKey: Key.lastCheck)
        defer { isChecking = false }

        do {
            let url = GitHubClient.apiBase.appending(path: "repos/\(Self.repository)/releases/latest")
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            request.setValue("Revvy", forHTTPHeaderField: "User-Agent")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.httpShouldHandleCookies = false
            let (data, response) = try await session.data(for: request, delegate: GitHubClient.SafeAPIRedirectDelegate())
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  Self.components(currentVersion) != nil,
                  let version = try Self.releaseVersion(from: data) else { throw URLError(.badServerResponse) }
            latestVersion = version
            defaults.set(version, forKey: Key.latest)
        } catch {
            // オフラインでも前回確認できた更新は残し、撮影中にエラーを出さない。
            checkFailed = true
        }
    }

    /// リリースの公開と DMG のアップロードの間に案内を出さない。
    static func releaseVersion(from data: Data) throws -> String? {
        struct Release: Decodable {
            struct Asset: Decodable {
                let name: String
                let state: String
            }
            let tagName: String
            let draft: Bool
            let prerelease: Bool
            let assets: [Asset]
        }
        let release = try GitHubClient.decoder.decode(Release.self, from: data)
        let tag = release.tagName
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard !release.draft, !release.prerelease, components(version) != nil,
              release.assets.contains(where: { $0.state == "uploaded" && $0.name == "Revvy-\(version).dmg" })
        else { return nil }
        return version
    }

    /// 0.10 > 0.9、1.2 == 1.2.0 として比較する。
    private static func components(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var numbers = [0, 0, 0]
        for (index, part) in parts.enumerated() {
            guard part.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(part) else { return nil }
            numbers[index] = number
        }
        return numbers
    }
}
#endif
