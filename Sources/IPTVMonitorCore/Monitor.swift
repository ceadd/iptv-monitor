import Foundation
import Observation
import os

/// Diagnostics: `log stream --predicate 'subsystem == "com.ceadd.iptvmonitor"'`. Never logs credentials.
let monitorLog = Logger(subsystem: "com.ceadd.iptvmonitor", category: "monitor")

public enum MonitorError: Error, LocalizedError {
    case accountsUnreadable
    public var errorDescription: String? {
        "Your saved accounts couldn't be read, so nothing will be changed or saved. Check the permissions of accounts.json in the data folder (Settings › Show in Finder). The app keeps trying."
    }
}

/// Owns the account list and runs checks on the user's interval.
@MainActor @Observable
public final class Monitor {
    public static let intervalKey = "intervalMinutes"
    public static let intervalRange = 5...1440
    public static let userAgentKey = "userAgent"
    public static let checkDelayKey = "checkDelaySeconds"
    public static let checkDelayRange = 0...60
    public static let defaultCheckDelay = 5

    public private(set) var accounts: [Account] = []
    public private(set) var checking: Set<UUID> = []
    public private(set) var isRefreshingAll = false
    public private(set) var nextRunAt: Date?
    public private(set) var importedLegacyCount: Int?
    public private(set) var saveError: String?
    /// The saved accounts exist but couldn't be read. Nothing is saved until they can be.
    public private(set) var loadFailed = false

    public var intervalMinutes: Int {
        get { storedInterval }
        set {
            let v = min(Self.intervalRange.upperBound, max(Self.intervalRange.lowerBound, newValue))
            // SwiftUI fields write the current value back (e.g. when the window appears). Treating that
            // as a change used to push the next run 30 minutes out every time, so checks never ran.
            guard v != storedInterval else { return }
            storedInterval = v
            defaults.set(v, forKey: Self.intervalKey)
            // Keep the schedule anchored to the last run, not to the moment the setting changed.
            if nextRunAt != nil { nextRunAt = (lastRunAt ?? now()).addingTimeInterval(intervalSeconds) }
        }
    }

    /// App-wide user-agent sent with every check (unless an account overrides it). Blank resets to VLC.
    public var userAgent: String {
        get { storedUserAgent }
        set {
            let v = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            storedUserAgent = v.isEmpty ? AppInfo.userAgent : v
            if v.isEmpty || v == AppInfo.userAgent { defaults.removeObject(forKey: Self.userAgentKey) }
            else { defaults.set(v, forKey: Self.userAgentKey) }
        }
    }

    /// Pause between accounts during a refresh, so providers don't see a burst of logins. Default 5 s.
    public var checkDelaySeconds: Int {
        get { storedCheckDelay }
        set {
            let v = min(Self.checkDelayRange.upperBound, max(Self.checkDelayRange.lowerBound, newValue))
            guard v != storedCheckDelay else { return }
            storedCheckDelay = v
            defaults.set(v, forKey: Self.checkDelayKey)
        }
    }

    public var intervalSeconds: TimeInterval { TimeInterval(intervalMinutes * 60) }
    public var attentionCount: Int { accounts.filter(\.needsAttention).count }

    private var storedInterval: Int
    /// When the last full refresh finished (or the newest saved check, at launch).
    @ObservationIgnored private var lastRunAt: Date?
    private var storedUserAgent: String
    private var storedCheckDelay: Int
    @ObservationIgnored private let store: AccountStore
    @ObservationIgnored private let secrets: SecretStore
    @ObservationIgnored private let checker: AccountChecker
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var oldPasswordsHandled = false
    /// How soon to try again when the Mac was offline.
    static let offlineRetry: TimeInterval = 60

    public init(store: AccountStore, secrets: SecretStore, checker: AccountChecker,
                defaults: UserDefaults = .standard,
                now: @escaping () -> Date = Date.init) {
        self.store = store
        self.secrets = secrets
        self.checker = checker
        self.defaults = defaults
        let delay = defaults.object(forKey: Self.checkDelayKey) as? Int ?? Self.defaultCheckDelay
        self.storedCheckDelay = min(Self.checkDelayRange.upperBound, max(Self.checkDelayRange.lowerBound, delay))
        self.now = now
        let ua = defaults.string(forKey: Self.userAgentKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.storedUserAgent = ua.isEmpty ? AppInfo.userAgent : ua
        let saved = defaults.integer(forKey: Self.intervalKey)
        self.storedInterval = saved == 0 ? 30
            : min(Self.intervalRange.upperBound, max(Self.intervalRange.lowerBound, saved))
    }

    // MARK: Lifecycle

    /// Imports legacy data if needed, loads accounts, runs an initial check if stale, and starts the loop. Idempotent.
    public func start() {
        guard loop == nil else { return }
        importedLegacyCount = try? LegacyImporter.importIfNeeded(directory: store.directory, secrets: secrets)
        loadAccounts()
        monitorLog.notice("start: \(self.accounts.count) accounts, interval \(self.intervalMinutes) min, next run \(String(describing: self.nextRunAt), privacy: .public)")
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.loadFailed { self.loadAccounts() }
                let due = self.isDue(at: self.now())
                monitorLog.debug("tick: due=\(due) refreshing=\(self.isRefreshingAll) next=\(String(describing: self.nextRunAt), privacy: .public)")
                if due { await self.refreshAll() }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func loadAccounts() {
        do { accounts = try store.load() }
        catch {
            loadFailed = true
            saveError = MonitorError.accountsUnreadable.errorDescription
            monitorLog.error("load failed: \((error as NSError).code)")
            return
        }
        if loadFailed { loadFailed = false; saveError = nil }
        if !accounts.isEmpty {
            let newest = accounts.compactMap(\.lastAttemptAt).max() ?? .distantPast
            lastRunAt = newest
            nextRunAt = newest.addingTimeInterval(intervalSeconds)
        }
    }

    public func clearImportNotice() { importedLegacyCount = nil }

    public func isDue(at date: Date) -> Bool {
        guard !accounts.isEmpty, !isRefreshingAll, let next = nextRunAt else { return false }
        return date >= next
    }

    /// Call after the Mac wakes from sleep.
    public func handleWake() {
        if isDue(at: now()) { Task { await refreshAll() } }
    }

    // MARK: Checking

    public func refreshAll() async {
        guard !isRefreshingAll else { return }
        isRefreshingAll = true
        let ids = accounts.map(\.id)
        var offline = false
        monitorLog.notice("refresh all: \(ids.count) accounts")
        for (i, id) in ids.enumerated() {
            if i > 0 && checkDelaySeconds > 0 { try? await Task.sleep(for: .seconds(checkDelaySeconds)) }
            if await checkOne(id) == .failure(.offline) {
                // No connection: the rest would only fail the same way. Try again soon instead.
                offline = true
                for rest in ids.dropFirst(i + 1) { mutate(rest) { $0.apply(.failure(.offline), now: now(), interval: intervalSeconds) } }
                break
            }
        }
        let finished = now()
        lastRunAt = finished
        nextRunAt = accounts.isEmpty ? nil : finished.addingTimeInterval(offline ? min(Self.offlineRetry, intervalSeconds) : intervalSeconds)
        isRefreshingAll = false
        await removeOldPlainTextPasswords()
        monitorLog.notice("refresh all done, next run \(String(describing: self.nextRunAt), privacy: .public)")
    }

    public func refresh(_ id: UUID) async {
        await checkOne(id)
    }

    /// The old app's renamed data file holds passwords in plain text. Once every account's password
    /// has been read back from the Keychain, that copy isn't needed.
    private func removeOldPlainTextPasswords() async {
        guard !oldPasswordsHandled, !loadFailed, !accounts.isEmpty else { return }
        let ids = accounts.map(\.id), secrets = self.secrets, directory = store.directory
        oldPasswordsHandled = await Task.detached {
            guard FileManager.default.fileExists(atPath: directory.appendingPathComponent(LegacyImporter.importedFileName).path) else { return true }
            guard ids.allSatisfy({ secrets.password(for: $0)?.isEmpty == false }) else { return false }
            return (try? LegacyImporter.removePasswords(directory: directory)) != nil
        }.value
    }

    /// Returns the outcome that was applied, or nil if none was.
    @discardableResult
    private func checkOne(_ id: UUID) async -> CheckOutcome? {
        guard !checking.contains(id), let acct = accounts.first(where: { $0.id == id }) else { return nil }
        // Mark as checking before any suspension point, so a manual refresh can't start a second check.
        checking.insert(id)
        defer { checking.remove(id) }
        let tag = String(id.uuidString.prefix(8))
        let (url, user) = (acct.url, acct.username)
        let agent = acct.userAgent ?? userAgent

        // Off the main thread: a Keychain access prompt must never freeze the window.
        let secrets = self.secrets
        guard let password = await Task.detached(operation: { secrets.password(for: id) }).value else {
            monitorLog.error("check \(tag, privacy: .public): no password in Keychain")
            mutate(id) { $0.apply(.failure(.missingPassword), now: now(), interval: intervalSeconds) }
            return .failure(.missingPassword)
        }
        monitorLog.notice("check \(tag, privacy: .public): request")
        let outcome = await checker.check(url: url, username: user, password: password, userAgent: agent)
        monitorLog.notice("check \(tag, privacy: .public): \(String(describing: outcome).prefix(80), privacy: .public)")
        // Discard results for accounts that were removed or edited while the check ran.
        guard let current = accounts.first(where: { $0.id == id }) else { return nil }
        guard current.url == url, current.username == user, current.userAgent == acct.userAgent,
              secrets.password(for: id) == password else {
            // Edited mid-check ("Save & Check" while this check was running): check again with the
            // new details instead of leaving the card on "Waiting for first check…".
            Task { [weak self] in await self?.checkOne(id) }
            return nil
        }
        mutate(id) { $0.apply(outcome, now: now(), interval: intervalSeconds) }
        return outcome
    }

    // MARK: Editing

    @discardableResult
    public func add(name: String, url: String, username: String, password: String, customizeLink: String?,
                    userAgent: String? = nil) throws -> UUID {
        guard !loadFailed else { throw MonitorError.accountsUnreadable }
        let a = Account(name: Self.displayName(name, url: url), url: url.trimmingCharacters(in: .whitespacesAndNewlines),
                        username: username.trimmingCharacters(in: .whitespacesAndNewlines), customizeLink: customizeLink,
                        userAgent: Self.cleanAgent(userAgent))
        try secrets.setPassword(password, for: a.id)
        accounts.append(a)
        if nextRunAt == nil { nextRunAt = now().addingTimeInterval(intervalSeconds) }
        persist()
        return a.id
    }

    /// `password` nil keeps the saved one. The Keychain is written off the main thread: macOS may ask for permission.
    public func update(_ id: UUID, name: String, url: String, username: String, password: String?, customizeLink: String?,
                       userAgent: String? = nil) async throws {
        guard accounts.contains(where: { $0.id == id }) else { return }
        if let password {
            let secrets = self.secrets
            try await Task.detached { try secrets.setPassword(password, for: id) }.value
        }
        guard let a = accounts.first(where: { $0.id == id }) else {   // removed while the Keychain was busy
            secrets.deletePassword(for: id)
            return
        }
        let url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let credsChanged = a.url != url || a.username != username || password != nil
        mutate(id) {
            $0.name = Self.displayName(name, url: url)
            $0.url = url
            $0.username = username
            $0.customizeLink = customizeLink
            $0.userAgent = Self.cleanAgent(userAgent)
            if credsChanged { $0.resetResults() }
        }
    }

    public func remove(_ id: UUID) {
        accounts.removeAll { $0.id == id }
        secrets.deletePassword(for: id)
        if accounts.isEmpty { nextRunAt = nil }
        persist()
    }

    /// Reads off the main thread, so a Keychain prompt can't freeze the window.
    public func password(for id: UUID) async -> String? {
        let secrets = self.secrets
        return await Task.detached { secrets.password(for: id) }.value
    }

    // MARK: Helpers

    private static func cleanAgent(_ ua: String?) -> String? {
        let v = ua?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return v.isEmpty ? nil : v
    }

    private static func displayName(_ name: String, url: String) -> String {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? URLBuilder.displayHost(url) : n
    }

    private func mutate(_ id: UUID, _ change: (inout Account) -> Void) {
        guard let i = accounts.firstIndex(where: { $0.id == id }) else { return }
        change(&accounts[i])
        persist()
    }

    private func persist() {
        guard !loadFailed else { return }   // never save over accounts that couldn't be read
        do { try store.save(accounts); saveError = nil }
        catch {
            saveError = "Couldn't save accounts: \(error.localizedDescription)"
            monitorLog.error("save failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
