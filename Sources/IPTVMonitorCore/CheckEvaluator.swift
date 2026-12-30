import Foundation

public enum DisplayState: Equatable, Sendable {
    case notChecked
    /// Showing good data; `warning` is set when the most recent check failed but we're not alarming yet.
    case ok(Snapshot, warning: String?)
    case problem(String)
}

public extension Account {
    static let loginRejectedMessage = "Login rejected — server reachable, but username/password not accepted."
    /// Consecutive failures needed before a card with good data turns into "Problem".
    static let failuresBeforeProblem = 2
    static let maxSessions = 10

    mutating func apply(_ outcome: CheckOutcome, now: Date, interval: TimeInterval) {
        if case .failure(let err) = outcome, err == .offline || err == .waitingForKeychain {
            // Says nothing about the account: keep its state (and "last checked" time) and just mention it.
            if failureStreak == 0 && !loginRejected { lastError = err.message }
            return
        }
        lastAttemptAt = now
        switch outcome {
        case .info(let info, let ms):
            let sawIdle = lastGood?.info.activeConnections == 0
            lastGood = Snapshot(info: info, latencyMs: ms, checkedAt: now)
            lastError = nil
            loginRejected = false
            failureStreak = 0
            recordActivity(info.activeConnections, now: now, interval: interval, sawIdle: sawIdle)
        case .loginRejected:
            loginRejected = true
            lastError = Self.loginRejectedMessage
            failureStreak = 0
        case .failure(let err):
            // Keep `loginRejected`: a network blip after a rejected login must not bring back the
            // old "Active" data. Only a definite answer (account info or another rejection) changes it.
            lastError = err.message
            failureStreak += 1
        }
    }

    var displayState: DisplayState {
        if loginRejected { return .problem(lastError ?? Self.loginRejectedMessage) }
        if let good = lastGood {
            if failureStreak == 0 { return .ok(good, warning: lastError) }
            if failureStreak < Self.failuresBeforeProblem {
                return .ok(good, warning: "Last check failed: \(lastError ?? "unknown error") · retrying")
            }
            return .problem(lastError ?? "Unknown error")
        }
        if failureStreak > 0 { return .problem(lastError ?? "Unknown error") }
        return .notChecked
    }

    var needsAttention: Bool {
        switch displayState {
        case .problem: return true
        case .ok(let s, _): return ["expired", "banned", "disabled"].contains(s.info.status.lowercased())
        case .notChecked: return false
        }
    }

    mutating func resetResults() {
        lastGood = nil
        lastAttemptAt = nil
        lastError = nil
        loginRejected = false
        failureStreak = 0
    }

    /// Consecutive in-use checks merge into one session (tolerating a couple of missed checks).
    /// A check that saw the account idle ends the session.
    private mutating func recordActivity(_ cons: Int?, now: Date, interval: TimeInterval, sawIdle: Bool) {
        guard let cons, cons > 0 else { return }
        if !sawIdle, var cur = sessions.first, now.timeIntervalSince(cur.end) <= interval * 2.5 {
            cur.end = now
            cur.peak = max(cur.peak, cons)
            sessions[0] = cur
        } else {
            sessions.insert(ActivitySession(start: now, end: now, peak: cons), at: 0)
        }
        if sessions.count > Self.maxSessions { sessions.removeLast(sessions.count - Self.maxSessions) }
    }
}
