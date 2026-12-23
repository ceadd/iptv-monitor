import Foundation
import Testing
@testable import IPTVMonitorCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func reply(_ exp: String) throws -> AccountInfo? {
    let body = #"{"user_info":{"auth":1,"status":"Active","exp_date":"# + exp + "}}"
    if case .info(let i) = try XtreamParser.parse(Data(body.utf8)) { return i }
    return nil
}
private func used(_ n: Int) -> CheckOutcome { .info(AccountInfo(status: "Active", activeConnections: n), latencyMs: 1) }

/// The first read takes a while, like one waiting on a Keychain prompt.
private final class SlowStore: SecretStore, @unchecked Sendable {
    let inner = InMemorySecretStore()
    let reading = DispatchSemaphore(value: 0), proceed = DispatchSemaphore(value: 0)
    func password(for id: UUID) -> String? {
        let v = inner.password(for: id)
        reading.signal(); proceed.wait()
        return v
    }
    func setPassword(_ p: String, for id: UUID) throws { try inner.setPassword(p, for: id) }
    func deletePassword(for id: UUID) { inner.deletePassword(for: id) }
}

@Suite struct RobustnessTests {
    @Test(arguments: [#""nan""#, #""inf""#, "1e30", "-1e30", #""99999999999999999999""#, "9223372036854775807", #""soon""#])
    func oddExpiryNeverCrashes(_ raw: String) throws {
        let i = try #require(try reply(raw))
        #expect(i.expiresAt == nil)
    }

    @Test func expiryUnknownVersusUnlimited() throws {
        #expect(try reply(#""nan""#)?.expiryUnknown == true)
        #expect(try reply(#""soon""#)?.expiryUnknown == true)
        #expect(try reply("null")?.expiryUnknown == nil)
        #expect(try reply("0")?.expiryUnknown == nil)
    }

    @Test func textExpiryDates() throws {
        #expect(try reply(#""2027-01-01""#)?.expiresAt == Date(timeIntervalSince1970: 1_798_761_600))
        #expect(try reply(#""2027-01-01 12:00:00""#)?.expiresAt == Date(timeIntervalSince1970: 1_798_804_800))
    }

    @Test func maintenanceReplyIsNotALoginRejection() {
        #expect(throws: CheckError.unexpectedResponse) {
            try XtreamParser.parse(Data(#"{"message":"Server under maintenance"}"#.utf8))
        }
    }

    @Test(arguments: ["ftp://h.tv", "http://h.tv:99999", "http://h.tv:0", "http://", "https:///", "my server"])
    func badAddresses(_ s: String) { #expect(URLBuilder.candidateBases(s) == []) }

    @Test func queryIsDropped() { #expect(URLBuilder.candidateBases("http://h.tv:8080/c/?x=1#y") == ["http://h.tv:8080/c"]) }

    @Test func idleCheckEndsSession() {
        var a = Account(name: "a", url: "h", username: "u")
        for (i, n) in [1, 0, 1].enumerated() { a.apply(used(n), now: t0 + Double(i) * 1800, interval: 1800) }
        #expect(a.sessions.count == 2)
    }

    @Test func missedCheckDoesNotEndSession() {
        var a = Account(name: "a", url: "h", username: "u")
        a.apply(used(1), now: t0, interval: 1800)
        a.apply(.failure(.timeout), now: t0 + 1800, interval: 1800)
        a.apply(used(1), now: t0 + 3600, interval: 1800)
        #expect(a.sessions.count == 1)
    }

    @Test func offlineIsNotTheAccountsFault() {
        var a = Account(name: "a", url: "h", username: "u")
        a.apply(used(0), now: t0, interval: 1800)
        for i in 1...5 { a.apply(.failure(.offline), now: t0 + Double(i) * 60, interval: 1800) }
        #expect(a.displayState == .ok(a.lastGood!, warning: CheckError.offline.message))
        #expect(!a.needsAttention && a.lastAttemptAt == t0)
        a.apply(used(0), now: t0 + 1800, interval: 1800)
        #expect(a.displayState == .ok(a.lastGood!, warning: nil))
        a.apply(.loginRejected, now: t0 + 3600, interval: 1800)
        a.apply(.failure(.offline), now: t0 + 3700, interval: 1800)
        #expect(a.displayState == .problem(Account.loginRejectedMessage))
    }

    @Test func slowReadCannotBringBackOldPassword() async throws {
        let base = SlowStore(), id = UUID()
        try base.inner.setPassword("OLD", for: id)
        let cached = CachedSecretStore(base: base)
        let result = await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            Thread.detachNewThread { c.resume(returning: cached.password(for: id)) }
            Thread.detachNewThread {
                base.reading.wait()
                try? cached.setPassword("NEW", for: id)
                base.proceed.signal()
            }
        }
        #expect(result == "NEW")
        #expect(cached.password(for: id) == "NEW")
    }

    @Test func savedFileIsPrivate() throws {
        let store = AccountStore(directory: tempDir())
        try store.save([Account(name: "a", url: "h", username: "u")])
        let mode = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }
}

@MainActor @Suite struct MonitorRobustnessTests {
    private func monitor(_ c: FakeChecker, _ dir: URL, _ secrets: SecretStore = InMemorySecretStore()) -> Monitor {
        let m = Monitor(store: AccountStore(directory: dir), secrets: secrets, checker: c,
                        defaults: UserDefaults(suiteName: UUID().uuidString)!, now: { t0 })
        m.checkDelaySeconds = 0
        return m
    }

    @Test func unreadableAccountsAreNeverOverwritten() throws {
        let dir = tempDir(), store = AccountStore(directory: dir)
        try store.save([Account(name: "keep", url: "h", username: "u")])
        let path = store.fileURL.path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
        let m = monitor(FakeChecker(), dir)
        m.start()
        #expect(m.loadFailed && m.saveError != nil)
        #expect(throws: MonitorError.self) { try m.add(name: "n", url: "h", username: "u", password: "p", customizeLink: nil) }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        #expect(try store.load().map(\.name) == ["keep"])
    }

    @Test func offlineStopsTheRoundAndRetriesSoon() async throws {
        let c = FakeChecker(), m = monitor(c, tempDir())
        for i in 0..<3 { _ = try m.add(name: "a\(i)", url: "h\(i)", username: "u\(i)", password: "p", customizeLink: nil) }
        await c.setOutcome(.failure(.offline))
        await m.refreshAll()
        #expect(await c.calls.count == 1)
        #expect(m.attentionCount == 0)
        #expect(m.nextRunAt == t0 + Monitor.offlineRetry)
        #expect(m.accounts.allSatisfy { $0.lastError == CheckError.offline.message })
    }

    @Test func userAgentEditDuringCheckRunsAgain() async throws {
        let c = FakeChecker(), m = monitor(c, tempDir())
        let id = try m.add(name: "a", url: "h", username: "u", password: "p", customizeLink: nil)
        await c.hold()
        let t = Task { await m.refresh(id) }
        while await c.calls.isEmpty { await Task.yield() }
        try await m.update(id, name: "a", url: "h", username: "u", password: nil, customizeLink: nil, userAgent: "New/1")
        await c.release()
        await t.value
        for _ in 0..<500 where await c.agents.count < 2 { try await Task.sleep(for: .milliseconds(2)) }
        #expect(await c.agents.last == "New/1")
    }

    @Test func updateWithoutPasswordKeepsItAndTheResults() async throws {
        let secrets = InMemorySecretStore(), m = monitor(FakeChecker(), tempDir(), secrets)
        let id = try m.add(name: "a", url: "h", username: "u", password: "p", customizeLink: nil)
        await m.refresh(id)
        try await m.update(id, name: "b", url: "h", username: "u", password: nil, customizeLink: nil)
        #expect(secrets.password(for: id) == "p")
        #expect(m.accounts[0].name == "b" && m.accounts[0].lastGood != nil)
        try await m.update(id, name: "b", url: "h", username: "u", password: "q", customizeLink: nil)
        #expect(secrets.password(for: id) == "q" && m.accounts[0].lastGood == nil)
    }

    private func oldFile(in dir: URL) throws -> URL {
        let f = dir.appendingPathComponent(LegacyImporter.importedFileName)
        try Data(#"[{"name":"x","url":"h","user":"u","pass":"plain-secret"}]"#.utf8).write(to: f)
        return f
    }

    @Test func oldPlainTextPasswordsAreRemovedOnceInKeychain() async throws {
        let dir = tempDir(), f = try oldFile(in: dir), secrets = InMemorySecretStore()
        let m = monitor(FakeChecker(), dir, secrets)
        let id = try m.add(name: "x", url: "h", username: "u", password: "plain-secret", customizeLink: nil)
        secrets.deletePassword(for: id)
        await m.refreshAll()                                  // not in the Keychain: keep the only copy
        #expect(try String(contentsOf: f, encoding: .utf8).contains("plain-secret"))
        try secrets.setPassword("plain-secret", for: id)
        await m.refreshAll()
        let text = try String(contentsOf: f, encoding: .utf8)
        #expect(!text.contains("plain-secret") && text.contains("\"name\""))
    }

    @Test func oldFileIsKeptWhenAccountsWereDamaged() async throws {
        let dir = tempDir(), f = try oldFile(in: dir)
        try Data("x".utf8).write(to: dir.appendingPathComponent("accounts.corrupt-1.json"))
        let m = monitor(FakeChecker(), dir)
        _ = try m.add(name: "new", url: "h", username: "u", password: "p", customizeLink: nil)
        await m.refreshAll()
        #expect(try String(contentsOf: f, encoding: .utf8).contains("plain-secret"))
    }
}
