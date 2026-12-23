import Foundation
import Testing
@testable import IPTVMonitorCore

actor FakeChecker: AccountChecker {
    private(set) var calls: [String] = []
    private(set) var agents: [String] = []
    var outcome: CheckOutcome = .info(AccountInfo(status: "Active", activeConnections: 0, maxConnections: 1), latencyMs: 100)
    private var holding = false
    private var waiter: CheckedContinuation<Void, Never>?

    func hold() { holding = true }
    func release() { holding = false; waiter?.resume(); waiter = nil }
    func setOutcome(_ o: CheckOutcome) { outcome = o }

    func check(url: String, username: String, password: String, userAgent: String) async -> CheckOutcome {
        calls.append(username)
        agents.append(userAgent)
        if holding { await withCheckedContinuation { waiter = $0 } }
        return outcome
    }
}

@MainActor
private func makeMonitor(_ checker: FakeChecker, now: Date = Date(timeIntervalSince1970: 1_800_000_000))
    -> (Monitor, AccountStore, InMemorySecretStore) {
    let store = AccountStore(directory: tempDir())
    let secrets = InMemorySecretStore()
    let defaults = UserDefaults(suiteName: UUID().uuidString)!
    let m = Monitor(store: store, secrets: secrets, checker: checker, defaults: defaults, now: { now })
    m.checkDelaySeconds = 0
    return (m, store, secrets)
}

@MainActor
private func waitUntil(_ cond: () async -> Bool) async {
    for _ in 0..<500 { if await cond() { return }; try? await Task.sleep(for: .milliseconds(2)) }
    Issue.record("timed out waiting")
}

@MainActor @Suite struct MonitorTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func addSavesAccountAndSecret() throws {
        let (m, store, secrets) = makeMonitor(FakeChecker())
        let id = try m.add(name: "  ", url: "http://host.tv:8080", username: "u", password: "p", customizeLink: nil)
        #expect(m.accounts.first?.name == "host.tv:8080")
        #expect(try store.load().map(\.id) == [id])
        #expect(secrets.password(for: id) == "p")
    }

    @Test func refreshAllChecksEachInOrderAndSchedules() async throws {
        let c = FakeChecker()
        let (m, _, _) = makeMonitor(c, now: now)
        _ = try m.add(name: "a", url: "h1", username: "u1", password: "p", customizeLink: nil)
        _ = try m.add(name: "b", url: "h2", username: "u2", password: "p", customizeLink: nil)
        await m.refreshAll()
        #expect(await c.calls == ["u1", "u2"])
        #expect(m.nextRunAt == now + 30 * 60)
        #expect(m.accounts.allSatisfy { $0.lastGood != nil })
    }

    @Test func isDue() async throws {
        let (m, _, _) = makeMonitor(FakeChecker(), now: now)
        #expect(!m.isDue(at: now))
        _ = try m.add(name: "a", url: "h1", username: "u1", password: "p", customizeLink: nil)
        await m.refreshAll()
        #expect(!m.isDue(at: now + 29 * 60))
        #expect(m.isDue(at: now + 30 * 60))
    }

    @Test func intervalClamped() {
        let (m, _, _) = makeMonitor(FakeChecker())
        #expect(m.intervalMinutes == 30)
        m.intervalMinutes = 2
        #expect(m.intervalMinutes == 5)
        m.intervalMinutes = 5000
        #expect(m.intervalMinutes == 1440)
    }

    @Test func noDuplicateConcurrentCheck() async throws {
        let c = FakeChecker()
        let (m, _, _) = makeMonitor(c)
        let id = try m.add(name: "a", url: "h1", username: "u1", password: "p", customizeLink: nil)
        await c.hold()
        let t = Task { await m.refresh(id) }
        await waitUntil { await c.calls.count == 1 }
        #expect(m.checking.contains(id))
        await m.refresh(id)
        #expect(await c.calls.count == 1)
        await c.release()
        await t.value
        #expect(!m.checking.contains(id))
    }

    @Test func removeDuringCheckDoesNotResurrect() async throws {
        let c = FakeChecker()
        let (m, store, secrets) = makeMonitor(c)
        let id = try m.add(name: "a", url: "h1", username: "u1", password: "p", customizeLink: nil)
        await c.hold()
        let t = Task { await m.refresh(id) }
        await waitUntil { await c.calls.count == 1 }
        m.remove(id)
        await c.release()
        await t.value
        #expect(m.accounts.isEmpty)
        #expect(try store.load().isEmpty)
        #expect(secrets.password(for: id) == nil)
    }

    @Test func editDuringCheckDiscardsResult() async throws {
        let c = FakeChecker()
        let (m, _, _) = makeMonitor(c)
        let id = try m.add(name: "a", url: "h1", username: "u1", password: "p", customizeLink: nil)
        await c.hold()
        let t = Task { await m.refresh(id) }
        await waitUntil { await c.calls.count == 1 }
        try await m.update(id, name: "a", url: "h2", username: "u1", password: "p", customizeLink: nil)
        await c.release()
        await t.value
        #expect(m.accounts.first?.lastGood == nil)
        #expect(m.accounts.first?.url == "h2")
    }

    @Test func saveAndCheckDuringACheckRunsAgainWithNewDetails() async throws {
        let c = FakeChecker()
        let (m, _, _) = makeMonitor(c)
        let id = try m.add(name: "a", url: "h1", username: "u1", password: "p", customizeLink: nil)
        await c.hold()
        let first = Task { await m.refresh(id) }
        await waitUntil { await c.calls.count == 1 }
        try await m.update(id, name: "a", url: "h2", username: "u2", password: "p", customizeLink: nil)
        await m.refresh(id)                            // what "Save & Check" does
        await c.release()
        await first.value
        await waitUntil { await c.calls.count == 2 }
        #expect(await c.calls == ["u1", "u2"])         // re-checked with the edited details
        await waitUntil { m.accounts.first?.lastGood != nil }
        #expect(m.accounts.first?.lastGood != nil)
    }

    @Test func missingPasswordIsProblem() async throws {
        let (m, _, secrets) = makeMonitor(FakeChecker())
        let id = try m.add(name: "a", url: "h1", username: "u1", password: "p", customizeLink: nil)
        secrets.deletePassword(for: id)
        await m.refresh(id)
        #expect(m.accounts.first?.displayState == .problem(CheckError.missingPassword.message))
    }

    @Test func userAgentGlobalAndPerAccount() async throws {
        let c = FakeChecker()
        let (m, store, _) = makeMonitor(c)
        #expect(m.userAgent == "VLC/3.0.21 LibVLC/3.0.21")
        _ = try m.add(name: "a", url: "h1", username: "u1", password: "p", customizeLink: nil)
        let b = try m.add(name: "b", url: "h2", username: "u2", password: "p", customizeLink: nil, userAgent: "  MyPlayer/1.0 ")
        await m.refreshAll()
        #expect(await c.agents == ["VLC/3.0.21 LibVLC/3.0.21", "MyPlayer/1.0"])
        #expect(try store.load().first { $0.id == b }?.userAgent == "MyPlayer/1.0")

        m.userAgent = "Custom/2"
        try await m.update(b, name: "b", url: "h2", username: "u2", password: "p", customizeLink: nil, userAgent: "")
        await m.refreshAll()
        #expect(await c.agents.suffix(2) == ["Custom/2", "Custom/2"])
        #expect(m.accounts.first { $0.id == b }?.userAgent == nil)

        m.userAgent = "   "
        #expect(m.userAgent == "VLC/3.0.21 LibVLC/3.0.21")
    }

    @Test func checkDelaySetting() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let m = Monitor(store: AccountStore(directory: tempDir()), secrets: InMemorySecretStore(),
                        checker: FakeChecker(), defaults: defaults)
        #expect(m.checkDelaySeconds == 5)
        m.checkDelaySeconds = -3
        #expect(m.checkDelaySeconds == 0)
        m.checkDelaySeconds = 500
        #expect(m.checkDelaySeconds == 60)
        m.checkDelaySeconds = 8
        let reloaded = Monitor(store: AccountStore(directory: tempDir()), secrets: InMemorySecretStore(),
                               checker: FakeChecker(), defaults: defaults)
        #expect(reloaded.checkDelaySeconds == 8)
    }

    @Test func waitsBetweenAccountsNotBefore() async throws {
        let c = FakeChecker()
        let (m, _, _) = makeMonitor(c)
        m.checkDelaySeconds = 1
        _ = try m.add(name: "a", url: "h1", username: "u1", password: "p", customizeLink: nil)
        let clock = ContinuousClock()
        var t = clock.now
        await m.refreshAll()                       // one account: no wait at all
        #expect(clock.now - t < .milliseconds(500))
        _ = try m.add(name: "b", url: "h2", username: "u2", password: "p", customizeLink: nil)
        t = clock.now
        await m.refreshAll()                       // two accounts: one 1 s wait between them
        let elapsed = clock.now - t
        #expect(elapsed >= .milliseconds(950) && elapsed < .milliseconds(1800))
    }

    @Test func startChecksStaleAccountsRightAway() async throws {
        // Accounts last checked a day ago must be re-checked as soon as the monitor starts.
        let dir = tempDir()
        let store = AccountStore(directory: dir)
        let secrets = InMemorySecretStore()
        var accts: [Account] = []
        for i in 0..<3 {
            var a = Account(name: "a\(i)", url: "h\(i)", username: "u\(i)")
            a.lastAttemptAt = Date().addingTimeInterval(-86_400)
            try secrets.setPassword("p", for: a.id)
            accts.append(a)
        }
        try store.save(accts)
        let c = FakeChecker()
        let m = Monitor(store: store, secrets: secrets, checker: c, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        m.checkDelaySeconds = 0
        m.start()
        await waitUntil { await c.calls.count == 3 }
        #expect(await c.calls == ["u0", "u1", "u2"])
    }

    @Test func writingSameIntervalDoesNotPostponeChecks() async throws {
        // The window writes the interval back when it appears; that must not push the schedule out.
        let dir = tempDir()
        let store = AccountStore(directory: dir)
        let secrets = InMemorySecretStore()
        var a = Account(name: "a", url: "h", username: "u")
        a.lastAttemptAt = now.addingTimeInterval(-86_400)
        try secrets.setPassword("p", for: a.id)
        try store.save([a])
        let m = Monitor(store: store, secrets: secrets, checker: FakeChecker(),
                        defaults: UserDefaults(suiteName: UUID().uuidString)!, now: { now })
        m.start()
        #expect(m.isDue(at: now))
        m.intervalMinutes = m.intervalMinutes          // what the header field does on appear
        #expect(m.isDue(at: now))                      // still overdue: checks must not be postponed
    }

    @Test func changingIntervalCountsFromLastRun() async throws {
        let c = FakeChecker()
        let (m, _, _) = makeMonitor(c, now: now)
        _ = try m.add(name: "a", url: "h1", username: "u1", password: "p", customizeLink: nil)
        await m.refreshAll()                           // last run at `now`
        m.intervalMinutes = 60
        #expect(m.nextRunAt == now + 60 * 60)
        m.intervalMinutes = 5
        #expect(m.nextRunAt == now + 5 * 60)
    }

    @Test func attentionCount() async throws {
        let c = FakeChecker()
        let (m, _, _) = makeMonitor(c)
        _ = try m.add(name: "a", url: "h1", username: "u1", password: "p", customizeLink: nil)
        await c.setOutcome(.loginRejected)
        await m.refreshAll()
        #expect(m.attentionCount == 1)
    }
}
