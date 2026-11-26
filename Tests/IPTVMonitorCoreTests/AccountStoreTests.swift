import Foundation
import Testing
@testable import IPTVMonitorCore

func tempDir() -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("iptvtest-" + UUID().uuidString)
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

@Suite struct AccountStoreTests {
    @Test func roundTripWithoutPasswords() throws {
        let dir = tempDir()
        let store = AccountStore(directory: dir)
        var a = Account(name: "Trex", url: "https://t1.example:443", username: "user1", customizeLink: "https://x.io")
        a.apply(.info(AccountInfo(status: "Active", expiresAt: Date(timeIntervalSince1970: 1_800_000_000), activeConnections: 1, maxConnections: 1), latencyMs: 500),
                now: Date(timeIntervalSince1970: 1_790_000_000), interval: 1800)
        try store.save([a])
        #expect(store.load() == [a])
        let text = try String(contentsOf: dir.appendingPathComponent("accounts.json"), encoding: .utf8)
        #expect(!text.contains("\"pass"))
    }

    @Test func missingFileIsEmpty() {
        #expect(AccountStore(directory: tempDir()).load() == [])
    }

    @Test func corruptFileIsSetAside() throws {
        let dir = tempDir()
        try Data("{not json".utf8).write(to: dir.appendingPathComponent("accounts.json"))
        #expect(AccountStore(directory: dir).load() == [])
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names.contains { $0.hasPrefix("accounts.corrupt-") && $0.hasSuffix(".json") })
        #expect(!names.contains("accounts.json"))
    }

    @Test func inMemorySecrets() throws {
        let s = InMemorySecretStore()
        let id = UUID()
        try s.setPassword("pw", for: id)
        #expect(s.password(for: id) == "pw")
        s.deletePassword(for: id)
        #expect(s.password(for: id) == nil)
    }
}
