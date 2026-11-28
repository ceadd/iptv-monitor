import AppKit
import IPTVMonitorCore
import Observation

/// Checks GitHub Releases for a newer version and installs it in place.
@MainActor @Observable
public final class Updater {
    public enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(ReleaseInfo)
        case downloading(ReleaseInfo)
        case installing(ReleaseInfo)
        case failed(String)
    }

    public static let autoCheckKey = "autoCheckUpdates"
    public static let dismissedKey = "dismissedUpdateVersion"
    static let checkEvery: TimeInterval = 24 * 3600

    public private(set) var state: State = .idle
    public private(set) var lastChecked: Date?
    /// Drives the "update available" dialog.
    public var showPrompt = false

    public var autoCheck: Bool {
        get { storedAutoCheck }
        set { storedAutoCheck = newValue; defaults.set(newValue, forKey: Self.autoCheckKey) }
    }

    public var available: ReleaseInfo? {
        switch state {
        case .available(let r), .downloading(let r), .installing(let r): return r
        default: return nil
        }
    }

    public var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    private var storedAutoCheck: Bool
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: @Sendable () async throws -> ReleaseInfo
    @ObservationIgnored private var loop: Task<Void, Never>?

    public init(defaults: UserDefaults = .standard,
                fetch: @escaping @Sendable () async throws -> ReleaseInfo = { try await UpdateCheck.fetchLatest() }) {
        self.defaults = defaults
        self.fetch = fetch
        self.storedAutoCheck = defaults.object(forKey: Self.autoCheckKey) as? Bool ?? true
    }

    /// Checks shortly after launch and then once a day, while automatic checks are on.
    public func startAutomaticChecks() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            while !Task.isCancelled {
                guard let self else { return }
                if self.autoCheck { await self.check(userInitiated: false) }
                try? await Task.sleep(for: .seconds(Self.checkEvery))
            }
        }
    }

    public func check(userInitiated: Bool) async {
        guard !isBusy else { return }
        let previous = state
        state = .checking
        do {
            let latest = try await fetch()
            lastChecked = Date()
            if UpdateCheck.isNewer(latest.version, than: AppInfo.version) {
                state = .available(latest)
                // Automatic checks pop the dialog once per version; the banner stays either way.
                if userInitiated || defaults.string(forKey: Self.dismissedKey) != latest.version { showPrompt = true }
            } else {
                state = .upToDate
            }
        } catch {
            lastChecked = Date()
            // A failed background check (offline, GitHub hiccup) keeps whatever was known before,
            // so an "update available" banner doesn't vanish just because one check failed.
            state = userInitiated ? .failed(Self.describe(error)) : previous
        }
    }

    /// "Later": don't pop the dialog again for this version (the banner stays).
    public func dismiss() {
        if let r = available { defaults.set(r.version, forKey: Self.dismissedKey) }
        showPrompt = false
    }

    public func openReleasePage() {
        if let r = available { NSWorkspace.shared.open(r.pageURL) }
    }

    /// Downloads, verifies and swaps in the new version, then relaunches.
    public func install() async {
        guard let release = available, !isBusy || state == .available(release) else { return }
        guard let url = release.downloadURL else {
            NSWorkspace.shared.open(release.pageURL)
            return
        }
        let current = Bundle.main.bundleURL
        state = .downloading(release)
        do {
            var req = URLRequest(url: url, timeoutInterval: 120)
            req.setValue("IPTVMonitor/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
            let (tmp, resp) = try await URLSession.shared.download(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
            guard code == 200 else { throw UpdateError.badResponse(code) }

            state = .installing(release)
            let (staging, newApp) = try await Task.detached {
                let staging = try UpdateInstaller.stagingDirectory(near: current)
                let zip = staging.appendingPathComponent("update.zip")
                try FileManager.default.moveItem(at: tmp, to: zip)
                let app = try UpdateInstaller.extract(zip: zip, expectedVersion: release.version, into: staging)
                try UpdateInstaller.verifySignature(app)
                return (staging, app)
            }.value
            defer { try? FileManager.default.removeItem(at: staging) }
            do {
                try UpdateInstaller.replace(appAt: current, with: newApp)
            } catch {
                throw InstallLocationError()
            }
            relaunch(at: current)
        } catch is InstallLocationError {
            state = .failed("IPTV Monitor couldn't replace itself at \(current.deletingLastPathComponent().path). Download the update from GitHub and drag it into Applications.")
            showPrompt = true
        } catch {
            state = .failed(Self.describe(error))
            showPrompt = true
        }
    }

    private struct InstallLocationError: Error {}

    /// Starts the new copy once this process has exited, then quits.
    private func relaunch(at app: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$0\"", app.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    private static func describe(_ error: Error) -> String {
        if let e = error as? LocalizedError, let d = e.errorDescription { return d }
        if let e = error as? URLError {
            return e.code == .notConnectedToInternet ? "You're offline — couldn't reach GitHub." : "Couldn't reach GitHub (\(e.localizedDescription))."
        }
        return error.localizedDescription
    }
}
