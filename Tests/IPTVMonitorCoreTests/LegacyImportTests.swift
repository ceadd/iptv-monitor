import Foundation
import Testing
@testable import IPTVMonitorCore

private let legacyJSON = """
[
  {"id":"a1","name":"Nova","url":"https://t1.example:443","user":"u1","pass":"p1","qr":"https://shop.example",
   "last":{"ok":true,"status":"Active","exp":1799625600000,"cons":0,"maxCons":1,"trial":false,"latency":1828,"checkedAt":1795000000000,"err":null},
   "sessions":[{"start":1790000000000,"end":1790003600000,"peak":1}]},
  {"id":"a2","name":"Dream","url":"e2.example","user":"u2","pass":"p+2","qr":"",
   "last":{"ok":false,"checkedAt":1795000000000,"err":"boom"}}
]
"""

@Suite struct LegacyImportTests {
    @Test func importsAndRenames() throws {
        let dir = tempDir()
        try Data(legacyJSON.utf8).write(to: dir.appendingPathComponent(LegacyImporter.legacyFileName))
        let secrets = InMemorySecretStore()
        let n = try LegacyImporter.importIfNeeded(directory: dir, secrets: secrets)
        #expect(n == 2)

        let accts = try AccountStore(directory: dir).load()
        #expect(accts.map(\.name) == ["Nova", "Dream"])
        #expect(accts[0].url == "https://t1.example:443" && accts[0].username == "u1")
        #expect(accts[0].customizeLink == "https://shop.example")
        #expect(accts[1].customizeLink == nil)
        let good = try #require(accts[0].lastGood)
        #expect(good.info.status == "Active")
        #expect(good.info.expiresAt == Date(timeIntervalSince1970: 1_799_625_600))
        #expect(good.latencyMs == 1828)
        #expect(accts[0].sessions == [ActivitySession(start: Date(timeIntervalSince1970: 1_790_000_000),
                                                      end: Date(timeIntervalSince1970: 1_790_003_600), peak: 1)])
        #expect(accts[1].lastGood == nil)
        #expect(secrets.password(for: accts[0].id) == "p1")
        #expect(secrets.password(for: accts[1].id) == "p+2")

        let fm = FileManager.default
        #expect(!fm.fileExists(atPath: dir.appendingPathComponent(LegacyImporter.legacyFileName).path))
        #expect(fm.fileExists(atPath: dir.appendingPathComponent(LegacyImporter.importedFileName).path))
        #expect(try LegacyImporter.importIfNeeded(directory: dir, secrets: secrets) == nil)
    }

    @Test func noLegacyFileDoesNothing() throws {
        #expect(try LegacyImporter.importIfNeeded(directory: tempDir(), secrets: InMemorySecretStore()) == nil)
    }
}
