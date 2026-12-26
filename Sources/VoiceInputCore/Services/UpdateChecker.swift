import AppKit
import Foundation

public enum UpdateCheckStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case updateAvailable(latestVersion: String, releaseURL: URL, releaseNotes: String)
    case failed(String)
}

/// Lightweight, zero-telemetry GitHub Releases update checker for VoiceInput.
public final class UpdateChecker: @unchecked Sendable {
    public static let shared = UpdateChecker()
    public static let releasesAPIURL = URL(string: "https://api.github.com/repos/acshameless/voice-input/releases/latest")!
    public static let releasesPageURL = URL(string: "https://github.com/acshameless/voice-input/releases/latest")!

    public static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session = session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 10
            config.timeoutIntervalForResource = 12
            self.session = URLSession(configuration: config)
        }
    }

    public func checkForUpdates() async -> UpdateCheckStatus {
        var req = URLRequest(url: Self.releasesAPIURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("VoiceInput/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return .failed("GitHub API unavailable")
            }
            let release = try JSONDecoder().decode(GitHubLatestRelease.self, from: data)
            let latest = release.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            let current = Self.currentVersion.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))

            if Self.isVersion(latest, newerThan: current) {
                let url = URL(string: release.htmlURL) ?? Self.releasesPageURL
                return .updateAvailable(latestVersion: latest, releaseURL: url, releaseNotes: release.body ?? "")
            }
            return .upToDate(currentVersion: current)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    public static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = candidate.split(separator: ".").compactMap { Int($0) }
        let b = current.split(separator: ".").compactMap { Int($0) }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }
}

private struct GitHubLatestRelease: Decodable {
    let tagName: String
    let htmlURL: String
    let body: String?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case body
    }
}
