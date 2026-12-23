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
        var a = Account(name: "Nova", url: "https://t1.example:443", username: "user1", customizeLink: "https://x.io")
        a.apply(.info(AccountInfo(status: "Active", expiresAt: Date(timeIntervalSince1970: 1_800_000_000), activeConnections: 1, maxConnections: 1), latencyMs: 500),
                now: Date(timeIntervalSince1970: 1_790_000_000), interval: 1800)
        try store.save([a])
        #expect(try store.load() == [a])
        let text = try String(contentsOf: dir.appendingPathComponent("accounts.json"), encoding: .utf8)
        #expect(!text.contains("\"pass"))
    }

    @Test func missingFileIsEmpty() throws {
        #expect(try AccountStore(directory: tempDir()).load() == [])
    }

    @Test func corruptFileIsSetAside() throws {
        let dir = tempDir()
        try Data("{not json".utf8).write(to: dir.appendingPathComponent("accounts.json"))
        #expect(try AccountStore(directory: dir).load() == [])
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names.contains { $0.hasPrefix("accounts.corrupt-") && $0.hasSuffix(".json") })
        #expect(!names.contains("accounts.json"))
    }

    @Test func cachedSecretsReadKeychainOncePerPassword() throws {
        final class Counting: SecretStore, @unchecked Sendable {
            var reads = 0; var values: [UUID: String] = [:]
            func password(for id: UUID) -> String? { reads += 1; return values[id] }
            func setPassword(_ p: String, for id: UUID) throws { values[id] = p }
            func deletePassword(for id: UUID) { values[id] = nil }
        }
        let base = Counting()
        let id = UUID()
        try base.setPassword("pw", for: id)
        let cached = CachedSecretStore(base: base)
        #expect(cached.password(for: id) == "pw")
        #expect(cached.password(for: id) == "pw")
        #expect(cached.password(for: id) == "pw")
        #expect(base.reads == 1)                       // the Keychain is asked only once
        try cached.setPassword("new", for: id)
        #expect(cached.password(for: id) == "new" && base.reads == 1)
        cached.deletePassword(for: id)
        #expect(cached.password(for: id) == nil)
        #expect(base.values[id] == nil)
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
