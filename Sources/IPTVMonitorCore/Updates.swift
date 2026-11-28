import Foundation

/// A published release on GitHub.
public struct ReleaseInfo: Equatable, Sendable {
    public var version: String
    public var notes: String
    public var pageURL: URL
    /// The app zip. nil when the release has no acceptable asset (then only the page can be opened).
    public var downloadURL: URL?

    public init(version: String, notes: String, pageURL: URL, downloadURL: URL?) {
        self.version = version
        self.notes = notes
        self.pageURL = pageURL
        self.downloadURL = downloadURL
    }
}

public enum UpdateError: Error, LocalizedError, Equatable {
    case badResponse(Int)
    case unreadableRelease
    case noDownload
    case unzipFailed
    case invalidBundle(String)
    case versionMismatch(expected: String, found: String)

    public var errorDescription: String? {
        switch self {
        case .badResponse(let code): return "GitHub answered with HTTP \(code). Try again later."
        case .unreadableRelease: return "Couldn't read the release information from GitHub."
        case .noDownload: return "This release has no app download attached."
        case .unzipFailed: return "The downloaded update couldn't be unpacked."
        case .invalidBundle(let why): return "The downloaded file isn't a valid IPTV Monitor app (\(why))."
        case .versionMismatch(let e, let f): return "The download is version \(f), expected \(e)."
        }
    }
}

public enum UpdateCheck {
    public static let latestURL = URL(string: "https://api.github.com/repos/\(AppInfo.repository)/releases/latest")!

    private struct GitHubRelease: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: String }
        let tag_name: String
        let html_url: String
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]
    }

    public static func parse(_ data: Data) throws -> ReleaseInfo {
        guard let r = try? JSONDecoder().decode(GitHubRelease.self, from: data),
              let page = URL(string: r.html_url) else { throw UpdateError.unreadableRelease }
        let version = r.tag_name.hasPrefix("v") ? String(r.tag_name.dropFirst()) : r.tag_name
        let asset = r.assets.first { $0.name.hasPrefix("IPTV-Monitor-") && $0.name.hasSuffix(".zip") }
        let download = asset.flatMap { URL(string: $0.browser_download_url) }.flatMap { isTrustedDownload($0) ? $0 : nil }
        return ReleaseInfo(version: version, notes: (r.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                           pageURL: page, downloadURL: download)
    }

    /// Only HTTPS downloads from GitHub itself are accepted.
    static func isTrustedDownload(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".github.com") || host.hasSuffix(".githubusercontent.com")
    }

    /// Numeric dotted-version comparison; a leading "v" is ignored and missing parts count as 0.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ v: String) -> [Int]? {
            let s = v.hasPrefix("v") ? String(v.dropFirst()) : v
            let p = s.split(separator: ".").map { Int($0) }
            return p.contains(nil) || p.isEmpty ? nil : p.compactMap { $0 }
        }
        guard let a = parts(candidate), let b = parts(current) else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Fetches the latest published (non-draft, non-prerelease) release. Uses normal, fully verified HTTPS.
    public static func fetchLatest(session: URLSession = .shared) async throws -> ReleaseInfo {
        var req = URLRequest(url: latestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("IPTVMonitor/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
        guard code == 200 else { throw UpdateError.badResponse(code) }
        return try parse(data)
    }
}

public enum UpdateInstaller {
    /// A scratch folder on the same volume as `app`, so the final swap is a fast, atomic rename.
    public static func stagingDirectory(near app: URL) throws -> URL {
        try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                    appropriateFor: app, create: true)
    }

    /// Unzips `zip` into `dir` and checks it is IPTV Monitor at `expectedVersion`. Returns the .app URL.
    public static func extract(zip: URL, expectedVersion: String, into dir: URL) throws -> URL {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zip.path, dir.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { throw UpdateError.unzipFailed }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw UpdateError.unzipFailed }

        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        guard let app = items.first(where: { $0.pathExtension == "app" }) else { throw UpdateError.invalidBundle("no app inside") }
        let plistURL = app.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw UpdateError.invalidBundle("missing Info.plist")
        }
        guard plist["CFBundleIdentifier"] as? String == AppInfo.bundleID else {
            throw UpdateError.invalidBundle("wrong bundle identifier")
        }
        let found = plist["CFBundleShortVersionString"] as? String ?? "?"
        guard found == expectedVersion else { throw UpdateError.versionMismatch(expected: expectedVersion, found: found) }
        return app
    }

    /// Checks the code signature is intact (the release build is ad-hoc signed).
    public static func verifySignature(_ app: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["--verify", "--deep", "--strict", app.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw UpdateError.invalidBundle("signature check failed") }
    }

    /// Removes extended attributes such as the "downloaded from the internet" quarantine flag, so the
    /// new version opens without a Gatekeeper prompt. (Files the app downloads itself normally don't
    /// get the flag; this is a safety net.) Same as `xattr -cr`.
    public static func clearQuarantine(_ app: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        p.arguments = ["-cr", app.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }

    /// Atomically swaps the installed app for the new one. Safe while the old app is running.
    public static func replace(appAt current: URL, with new: URL) throws {
        _ = try FileManager.default.replaceItemAt(current, withItemAt: new)
    }
}
