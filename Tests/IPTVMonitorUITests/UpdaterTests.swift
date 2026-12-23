import Foundation
import Testing
@testable import IPTVMonitorCore
@testable import IPTVMonitorUI

private actor Script {
    var results: [Result<ReleaseInfo, Error>]
    init(_ r: [Result<ReleaseInfo, Error>]) { results = r }
    func next() throws -> ReleaseInfo { try results.removeFirst().get() }
}

private let newer = ReleaseInfo(version: "99.0.0", notes: "", pageURL: URL(string: "https://github.com/x")!,
                                downloadURL: URL(string: "https://github.com/x/IPTV-Monitor-99.0.0.zip")!)

@MainActor @Suite struct UpdaterTests {
    @Test func failedAutomaticCheckKeepsKnownUpdate() async {
        let script = Script([.success(newer), .failure(URLError(.notConnectedToInternet))])
        let u = Updater(defaults: UserDefaults(suiteName: UUID().uuidString)!, fetch: { try await script.next() })
        await u.check(userInitiated: false)
        #expect(u.available == newer)
        await u.check(userInitiated: false)          // offline this time
        #expect(u.available == newer)                // banner must not vanish
    }

    @Test func failedManualCheckReportsError() async {
        let script = Script([.failure(URLError(.notConnectedToInternet))])
        let u = Updater(defaults: UserDefaults(suiteName: UUID().uuidString)!, fetch: { try await script.next() })
        await u.check(userInitiated: true)
        guard case .failed = u.state else { Issue.record("\(u.state)"); return }
    }

    @Test func askingForAnUpdateOpensTheWindow() async {
        let script = Script([.success(newer), .success(newer)])
        let u = Updater(defaults: UserDefaults(suiteName: UUID().uuidString)!, fetch: { try await script.next() })
        var opened = 0
        u.showWindow = { opened += 1 }
        await u.check(userInitiated: false)          // in the background: don't pop the window up
        #expect(opened == 0 && u.showPrompt)
        await u.check(userInitiated: true)
        #expect(opened == 1 && u.showPrompt)
    }
}
