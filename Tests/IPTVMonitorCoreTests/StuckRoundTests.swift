import Foundation
import Testing
@testable import IPTVMonitorCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let good = CheckOutcome.info(AccountInfo(status: "Active", activeConnections: 0), latencyMs: 1)

/// Answers per username; anything not listed is a normal reply.
private actor ScriptedChecker: AccountChecker {
    private(set) var calls: [String] = []
    let replies: [String: CheckOutcome]
    init(_ replies: [String: CheckOutcome] = [:]) { self.replies = replies }
    func check(url: String, username: String, password: String, userAgent: String) async -> CheckOutcome {
        calls.append(username)
        return replies[username] ?? good
    }
}

/// Reads for `stuck` wait until `answer()`, like an unanswered Keychain prompt.
private final class PromptingStore: SecretStore, @unchecked Sendable {
    private let inner = InMemorySecretStore()
    private let cond = NSCondition()
    private var stuck: UUID?
    private var allowed = true
    private var reads = 0
    var readsOfStuck: Int { cond.withLock { reads } }
    func block(_ id: UUID) { cond.withLock { stuck = id } }
    func answer(allow: Bool) { cond.withLock { allowed = allow; stuck = nil; cond.broadcast() } }
    func password(for id: UUID) -> String? {
        let ok: Bool = cond.withLock {
            guard id == stuck else { return true }
            reads += 1
            while stuck == id { cond.wait() }
            return allowed
        }
        return ok ? inner.password(for: id) : nil
    }
    func setPassword(_ p: String, for id: UUID) throws { try inner.setPassword(p, for: id) }
    func deletePassword(for id: UUID) { inner.deletePassword(for: id) }
}

@MainActor @Suite struct StuckRoundTests {
    private func monitor(_ c: AccountChecker, dir: URL = tempDir(), secrets: SecretStore = InMemorySecretStore(),
                         networkIsUp: Bool = true) -> Monitor {
        let m = Monitor(store: AccountStore(directory: dir), secrets: secrets, checker: c,
                        defaults: UserDefaults(suiteName: UUID().uuidString)!, now: { t0 },
                        networkIsUp: { networkIsUp }, keychainWait: .milliseconds(50))
        m.checkDelaySeconds = 0
        return m
    }

    private func add(_ m: Monitor, _ names: String...) throws -> [UUID] {
        try names.map { try m.add(name: $0, url: "h", username: $0, password: "p", customizeLink: nil) }
    }

    private func waitUntil(_ cond: () async -> Bool) async {
        for _ in 0..<1000 { if await cond() { return }; try? await Task.sleep(for: .milliseconds(2)) }
        Issue.record("timed out waiting")
    }

    // MARK: One unreachable server

    @Test func oneUnreachableServerDoesNotStopTheOthers() async throws {
        let c = ScriptedChecker(["lan": .failure(.offline)]), m = monitor(c)
        _ = try add(m, "a", "lan", "b")
        await m.refreshAll()
        #expect(await c.calls == ["a", "lan", "b"])
        #expect(m.accounts[2].lastGood != nil)
        #expect(m.nextRunAt == t0 + 30 * 60)       // not every minute
    }

    @Test func unreachableServerBecomesAProblemAfterTwoFailures() async throws {
        let m = monitor(ScriptedChecker(["lan": .failure(.offline)]))
        _ = try add(m, "a", "lan")
        await m.refreshAll(); await m.refreshAll()
        #expect(m.accounts[1].displayState == .problem(CheckError.unreachable.message))
    }

    // MARK: Unanswered Keychain prompt

    @Test(.timeLimit(.minutes(1))) func unansweredPromptDoesNotStopTheRound() async throws {
        let c = ScriptedChecker(), s = PromptingStore(), m = monitor(c, secrets: s)
        let ids = try add(m, "a", "b", "c")
        s.block(ids[1])
        let round = Task { await m.refreshAll() }
        await waitUntil { await c.calls.contains("c") }
        s.answer(allow: true)                      // also lets the unfixed version finish
        await round.value
        #expect(await c.calls.prefix(2) == ["a", "c"])
        #expect(!m.isRefreshingAll)
    }

    @Test(.timeLimit(.minutes(1))) func answeringThePromptLaterChecksThatAccount() async throws {
        let c = ScriptedChecker(), s = PromptingStore(), m = monitor(c, secrets: s)
        let ids = try add(m, "a", "b")
        s.block(ids[1])
        let rounds = Task { await m.refreshAll(); await m.refreshAll() }
        try await Task.sleep(for: .milliseconds(400))
        #expect(m.accounts[1].lastError == CheckError.waitingForKeychain.message)
        #expect(m.attentionCount == 0)
        #expect(s.readsOfStuck == 1)               // no second prompt on top of the first
        s.answer(allow: true)
        await rounds.value
        await waitUntil { m.accounts[1].lastGood != nil }
        #expect(await c.calls.contains("b"))
    }

    @Test(.timeLimit(.minutes(1))) func denyingThePromptLaterShowsTheProblem() async throws {
        let c = ScriptedChecker(), s = PromptingStore(), m = monitor(c, secrets: s)
        let ids = try add(m, "a")
        s.block(ids[0])
        let round = Task { await m.refreshAll() }
        try await Task.sleep(for: .milliseconds(200))
        #expect(!m.isRefreshingAll)
        s.answer(allow: false)
        await round.value
        await waitUntil { m.accounts[0].lastError == CheckError.missingPassword.message }
        #expect(s.readsOfStuck == 1)
    }

    // MARK: Damaged account list

    private func damage(_ dir: URL, _ change: (inout [[String: Any]]) -> Void) throws {
        let store = AccountStore(directory: dir)
        try store.save((0..<4).map { Account(name: "a\($0)", url: "h\($0)", username: "u\($0)") })
        var j = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [[String: Any]])
        change(&j)
        try JSONSerialization.data(withJSONObject: j).write(to: store.fileURL)
    }

    @Test func damagedDetailsDoNotLoseTheAccount() throws {
        let dir = tempDir()
        try damage(dir) { $0[2]["sessions"] = "junk"; $0[2]["name"] = nil }
        let m = monitor(ScriptedChecker(), dir: dir)
        m.start()
        #expect(m.accounts.map(\.username) == ["u0", "u1", "u2", "u3"])
        #expect(m.recovery?.kept == 4 && m.recovery?.lost == 0)
    }

    @Test func unusableEntryIsReportedAndTheOthersKept() throws {
        let dir = tempDir()
        try damage(dir) { $0[1]["url"] = nil }
        let original = try Data(contentsOf: AccountStore(directory: dir).fileURL)
        let m = monitor(ScriptedChecker(), dir: dir)
        m.start()
        #expect(m.accounts.map(\.name) == ["a0", "a2", "a3"])
        let r = try #require(m.recovery)
        #expect(r.kept == 3 && r.lost == 1)
        #expect(try Data(contentsOf: dir.appendingPathComponent(r.copyName)) == original)
        #expect(try AccountStore(directory: dir).load().count == 3)      // repaired on disk
    }

    @Test func unreadableListIsReported() throws {
        let dir = tempDir()
        try Data("[{\"id\":".utf8).write(to: AccountStore(directory: dir).fileURL)
        let m = monitor(ScriptedChecker(), dir: dir)
        m.start()
        #expect(m.accounts.isEmpty)
        #expect(m.recovery?.copyName.hasPrefix("accounts.corrupt-") == true)
    }
}
