import Foundation
import Observation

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

    public var intervalMinutes: Int {
        get { storedInterval }
        set {
            let v = min(Self.intervalRange.upperBound, max(Self.intervalRange.lowerBound, newValue))
            storedInterval = v
            defaults.set(v, forKey: Self.intervalKey)
            if nextRunAt != nil { nextRunAt = now().addingTimeInterval(intervalSeconds) }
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
            storedCheckDelay = v
            defaults.set(v, forKey: Self.checkDelayKey)
        }
    }

    public var intervalSeconds: TimeInterval { TimeInterval(intervalMinutes * 60) }
    public var attentionCount: Int { accounts.filter(\.needsAttention).count }

    private var storedInterval: Int
    private var storedUserAgent: String
    private var storedCheckDelay: Int
    @ObservationIgnored private let store: AccountStore
    @ObservationIgnored private let secrets: SecretStore
    @ObservationIgnored private let checker: AccountChecker
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var loop: Task<Void, Never>?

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
        accounts = store.load()
        if !accounts.isEmpty {
            let newest = accounts.compactMap(\.lastAttemptAt).max() ?? .distantPast
            nextRunAt = newest.addingTimeInterval(intervalSeconds)
        }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.isDue(at: self.now()) { await self.refreshAll() }
                try? await Task.sleep(for: .seconds(30))
            }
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
        for (i, id) in ids.enumerated() {
            if i > 0 && checkDelaySeconds > 0 { try? await Task.sleep(for: .seconds(checkDelaySeconds)) }
            await checkOne(id)
        }
        nextRunAt = now().addingTimeInterval(intervalSeconds)
        isRefreshingAll = false
    }

    public func refresh(_ id: UUID) async {
        await checkOne(id)
    }

    private func checkOne(_ id: UUID) async {
        guard !checking.contains(id), let acct = accounts.first(where: { $0.id == id }) else { return }
        guard let password = secrets.password(for: id) else {
            mutate(id) { $0.apply(.failure(.missingPassword), now: now(), interval: intervalSeconds) }
            return
        }
        checking.insert(id)
        let (url, user) = (acct.url, acct.username)
        let agent = acct.userAgent ?? userAgent
        let outcome = await checker.check(url: url, username: user, password: password, userAgent: agent)
        checking.remove(id)
        // Discard results for accounts that were removed or edited while the check ran.
        guard let current = accounts.first(where: { $0.id == id }),
              current.url == url, current.username == user,
              secrets.password(for: id) == password else { return }
        mutate(id) { $0.apply(outcome, now: now(), interval: intervalSeconds) }
    }

    // MARK: Editing

    @discardableResult
    public func add(name: String, url: String, username: String, password: String, customizeLink: String?,
                    userAgent: String? = nil) throws -> UUID {
        let a = Account(name: Self.displayName(name, url: url), url: url.trimmingCharacters(in: .whitespacesAndNewlines),
                        username: username.trimmingCharacters(in: .whitespacesAndNewlines), customizeLink: customizeLink,
                        userAgent: Self.cleanAgent(userAgent))
        try secrets.setPassword(password, for: a.id)
        accounts.append(a)
        if nextRunAt == nil { nextRunAt = now().addingTimeInterval(intervalSeconds) }
        persist()
        return a.id
    }

    public func update(_ id: UUID, name: String, url: String, username: String, password: String, customizeLink: String?,
                       userAgent: String? = nil) throws {
        guard let a = accounts.first(where: { $0.id == id }) else { return }
        let url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let credsChanged = a.url != url || a.username != username || secrets.password(for: id) != password
        if secrets.password(for: id) != password { try secrets.setPassword(password, for: id) }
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

    public func password(for id: UUID) -> String? { secrets.password(for: id) }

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
        do { try store.save(accounts); saveError = nil }
        catch { saveError = "Couldn't save accounts: \(error.localizedDescription)" }
    }
}
