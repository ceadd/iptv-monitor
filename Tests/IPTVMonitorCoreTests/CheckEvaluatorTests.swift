import Foundation
import Testing
@testable import IPTVMonitorCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let interval: TimeInterval = 30 * 60
private func ok(_ cons: Int = 0, status: String = "Active") -> CheckOutcome {
    .info(AccountInfo(status: status, expiresAt: nil, activeConnections: cons, maxConnections: 2), latencyMs: 300)
}

@Suite struct CheckEvaluatorTests {
    @Test func freshIsNotChecked() {
        #expect(Account(name: "a", url: "h", username: "u").displayState == .notChecked)
    }

    @Test func successIsOk() {
        var a = Account(name: "a", url: "h", username: "u")
        a.apply(ok(), now: t0, interval: interval)
        guard case .ok(let s, let w) = a.displayState else { Issue.record("\(a.displayState)"); return }
        #expect(s.latencyMs == 300 && s.checkedAt == t0 && w == nil)
        #expect(a.failureStreak == 0 && !a.loginRejected && a.lastAttemptAt == t0)
    }

    @Test func oneFailureKeepsLastGoodWithWarning() {
        var a = Account(name: "a", url: "h", username: "u")
        a.apply(ok(), now: t0, interval: interval)
        let snap = a.lastGood
        a.apply(.failure(.timeout), now: t0 + 60, interval: interval)
        #expect(a.displayState == .ok(snap!, warning: "Last check failed: \(CheckError.timeout.message) · retrying"))
        #expect(a.failureStreak == 1)
    }

    @Test func twoFailuresIsProblemThenRecovers() {
        var a = Account(name: "a", url: "h", username: "u")
        a.apply(ok(), now: t0, interval: interval)
        a.apply(.failure(.timeout), now: t0 + 60, interval: interval)
        a.apply(.failure(.blocked), now: t0 + 120, interval: interval)
        #expect(a.displayState == .problem(CheckError.blocked.message))
        a.apply(ok(), now: t0 + 180, interval: interval)
        guard case .ok(_, nil) = a.displayState else { Issue.record("\(a.displayState)"); return }
        #expect(a.failureStreak == 0)
    }

    @Test func failureWithoutHistoryIsProblem() {
        var a = Account(name: "a", url: "h", username: "u")
        a.apply(.failure(.dnsFailure), now: t0, interval: interval)
        #expect(a.displayState == .problem(CheckError.dnsFailure.message))
    }

    @Test func loginRejectedIsImmediate() {
        var a = Account(name: "a", url: "h", username: "u")
        a.apply(ok(), now: t0, interval: interval)
        a.apply(.loginRejected, now: t0 + 60, interval: interval)
        #expect(a.displayState == .problem("Login rejected — server reachable, but username/password not accepted."))
        #expect(a.needsAttention)
    }

    @Test func rejectedLoginStaysProblemThroughNetworkBlips() {
        var a = Account(name: "a", url: "h", username: "u")
        a.apply(ok(), now: t0, interval: interval)
        a.apply(.loginRejected, now: t0 + 60, interval: interval)
        a.apply(.failure(.timeout), now: t0 + 120, interval: interval)
        guard case .problem = a.displayState else { Issue.record("card went back to \(a.displayState)"); return }
        a.apply(ok(), now: t0 + 180, interval: interval)   // a definite good answer clears it
        guard case .ok(_, nil) = a.displayState else { Issue.record("\(a.displayState)"); return }
    }

    @Test func activityMergesAndSplits() {
        var a = Account(name: "a", url: "h", username: "u")
        a.apply(ok(1), now: t0, interval: interval)
        a.apply(ok(2), now: t0 + 600, interval: interval)
        #expect(a.sessions == [ActivitySession(start: t0, end: t0 + 600, peak: 2)])
        a.apply(ok(0), now: t0 + 1200, interval: interval)
        #expect(a.sessions.count == 1)
        a.apply(ok(1), now: t0 + 3 * 3600, interval: interval)
        #expect(a.sessions.count == 2)
        #expect(a.sessions[0].start == t0 + 3 * 3600)
    }

    @Test func activityCappedAt10() {
        var a = Account(name: "a", url: "h", username: "u")
        for i in 0..<25 { a.apply(ok(1), now: t0 + Double(i) * 86400, interval: interval) }
        #expect(a.sessions.count == 10)
        #expect(a.sessions[0].start == t0 + 24 * 86400)
    }

    @Test func attention() {
        var a = Account(name: "a", url: "h", username: "u")
        a.apply(ok(status: "Active"), now: t0, interval: interval)
        #expect(!a.needsAttention)
        a.apply(ok(status: "Expired"), now: t0, interval: interval)
        #expect(a.needsAttention)
    }

    @Test func resetKeepsSessions() {
        var a = Account(name: "a", url: "h", username: "u")
        a.apply(ok(1), now: t0, interval: interval)
        a.apply(.failure(.timeout), now: t0 + 1, interval: interval)
        a.resetResults()
        #expect(a.displayState == .notChecked && a.failureStreak == 0 && a.sessions.count == 1)
    }
}
