import Foundation

/// What a panel reports about an account.
public struct AccountInfo: Codable, Equatable, Sendable {
    public var status: String
    /// `nil` means unlimited, unless `expiryUnknown` is set.
    public var expiresAt: Date?
    public var activeConnections: Int?
    public var maxConnections: Int?
    public var isTrial: Bool
    public var createdAt: Date?
    /// The server sent an expiry date that couldn't be read. Optional so older saved files still load.
    public var expiryUnknown: Bool?

    public init(status: String, expiresAt: Date? = nil, activeConnections: Int? = nil,
                maxConnections: Int? = nil, isTrial: Bool = false, createdAt: Date? = nil,
                expiryUnknown: Bool? = nil) {
        self.expiryUnknown = expiryUnknown
        self.createdAt = createdAt
        self.status = status
        self.expiresAt = expiresAt
        self.activeConnections = activeConnections
        self.maxConnections = maxConnections
        self.isTrial = isTrial
    }
}

/// The last successful check.
public struct Snapshot: Codable, Equatable, Sendable {
    public var info: AccountInfo
    public var latencyMs: Int
    public var checkedAt: Date

    public init(info: AccountInfo, latencyMs: Int, checkedAt: Date) {
        self.info = info
        self.latencyMs = latencyMs
        self.checkedAt = checkedAt
    }
}

/// A stretch of time during which checks saw the account in use.
public struct ActivitySession: Codable, Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var peak: Int

    public init(start: Date, end: Date, peak: Int) {
        self.start = start
        self.end = end
        self.peak = peak
    }
}

/// A monitored account. The password is NOT stored here — it lives in the Keychain.
public struct Account: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var url: String
    public var username: String
    public var customizeLink: String?
    /// Overrides the app-wide user-agent for this account. nil = use the app-wide one.
    public var userAgent: String?
    public var lastGood: Snapshot?
    public var lastAttemptAt: Date?
    public var lastError: String?
    public var loginRejected: Bool
    public var failureStreak: Int
    public var sessions: [ActivitySession]

    public init(id: UUID = UUID(), name: String, url: String, username: String,
                customizeLink: String? = nil, userAgent: String? = nil, lastGood: Snapshot? = nil, lastAttemptAt: Date? = nil,
                lastError: String? = nil, loginRejected: Bool = false, failureStreak: Int = 0,
                sessions: [ActivitySession] = []) {
        self.id = id
        self.name = name
        self.url = url
        self.username = username
        self.customizeLink = customizeLink
        self.userAgent = userAgent
        self.lastGood = lastGood
        self.lastAttemptAt = lastAttemptAt
        self.lastError = lastError
        self.loginRejected = loginRejected
        self.failureStreak = failureStreak
        self.sessions = sessions
    }
}

/// Why a check failed. `message` is shown to the user and never contains the URL or credentials.
public enum CheckError: Error, Equatable, Sendable {
    case invalidURL
    case dnsFailure
    case timeout
    case connectionFailed
    case tlsFailure
    case blocked
    case http(Int)
    case unexpectedResponse
    case missingPassword
    /// This Mac has no network connection, so nothing is known about the server.
    case offline
    /// The Mac is online, but macOS says this one server can't be reached from it.
    case unreachable
    /// macOS is asking for permission to read the password, and nobody has answered yet.
    case waitingForKeychain

    public var message: String {
        switch self {
        case .invalidURL: return "The server URL doesn't look valid."
        case .dnsFailure: return "Can't find the server — check the URL."
        case .timeout: return "The server isn't responding (timed out)."
        case .connectionFailed: return "Couldn't connect — the server refused or dropped the connection."
        case .tlsFailure: return "Secure connection failed — try http:// instead of https://."
        case .blocked: return "Blocked by the server — it refused this request."
        case .http(let code): return "The server returned an error (HTTP \(code))."
        case .unexpectedResponse: return "The server answered, but not with account data."
        case .missingPassword: return "Password missing from the Keychain — click Edit and re-enter it."
        case .unreachable: return "This Mac can't reach the server. If it's on your own network, allow IPTV Monitor in System Settings › Privacy & Security › Local Network."
        case .waitingForKeychain: return "Waiting for you to answer the macOS Keychain prompt — this account will be checked right after."
        case .offline: return "You're offline — this account will be checked when you're connected again."
        }
    }

    /// Network-level problems worth retrying (or trying the other scheme for).
    var isTransport: Bool {
        switch self {
        case .dnsFailure, .timeout, .connectionFailed, .tlsFailure: return true
        default: return false
        }
    }
}
