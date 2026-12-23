import Foundation

public enum ParsedLogin: Equatable, Sendable {
    case info(AccountInfo)
    case rejected
}

/// A JSON value that may arrive as a string, number, bool or null — Xtream panels mix them freely.
struct LenientValue: Decodable {
    let raw: Any?

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { raw = nil }
        else if let v = try? c.decode(Bool.self) { raw = v }
        else if let v = try? c.decode(Int.self) { raw = v }
        else if let v = try? c.decode(Double.self) { raw = v }
        else if let v = try? c.decode(String.self) { raw = v }
        else { raw = nil }  // arrays/objects: ignore
    }

    var stringValue: String? {
        switch raw {
        case let s as String: return s
        case let i as Int: return String(i)
        case let d as Double: return String(d)
        case let b as Bool: return b ? "1" : "0"
        default: return nil
        }
    }

    var intValue: Int? {
        switch raw {
        case let i as Int: return i
        case let d as Double: return Self.int(d)
        case let b as Bool: return b ? 1 : 0
        case let s as String:
            let t = s.trimmingCharacters(in: .whitespaces)
            return Int(t) ?? Double(t).flatMap(Self.int)
        default: return nil
        }
    }

    /// `Int(_: Double)` crashes on NaN, infinity and out-of-range values, and servers can send those.
    private static func int(_ d: Double) -> Int? { Int(exactly: d.rounded(.towardZero)) }

    var boolValue: Bool {
        switch raw {
        case let b as Bool: return b
        case let s as String: return ["1", "true", "yes"].contains(s.lowercased())
        default: return (intValue ?? 0) != 0
        }
    }
}

private struct LoginEnvelope: Decodable {
    let userInfo: [String: LenientValue]?
    /// A non-empty reply without any `user_info`, such as {"message":"Server under maintenance"}.
    let isUnrelated: Bool

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let key = Key(stringValue: "user_info")
        isUnrelated = !c.allKeys.isEmpty && !c.contains(key)
        // user_info may be an object, an empty array, or missing.
        userInfo = try? c.decodeIfPresent([String: LenientValue].self, forKey: key)
    }
}

public enum XtreamParser {
    static func looksLikeHTML(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("<") { return true }
        let head = t.prefix(2048).lowercased()
        return head.contains("<html") || head.contains("<!doctype") || head.contains("<head")
    }

    public static func parse(_ data: Data) throws(CheckError) -> ParsedLogin {
        let text = String(decoding: data, as: UTF8.self)
        // A web page instead of JSON means a firewall/Cloudflare/"access denied" page. Those pages
        // usually contain braces (CSS, scripts), so this is decided only after JSON parsing fails.
        let notAccountData: CheckError = looksLikeHTML(text) ? .blocked : .unexpectedResponse
        guard let start = text.firstIndex(of: "{") else { throw notAccountData }
        let json = Data(text[start...].utf8)
        let envelope: LoginEnvelope
        do { envelope = try JSONDecoder().decode(LoginEnvelope.self, from: json) }
        catch { throw notAccountData }

        if envelope.isUnrelated { throw .unexpectedResponse }
        guard let ui = envelope.userInfo, !ui.isEmpty else { return .rejected }
        let auth = ui["auth"]?.intValue
        if auth == 0 { return .rejected }

        var status = ui["status"]?.stringValue?.trimmingCharacters(in: .whitespaces) ?? ""
        if status.isEmpty {
            guard auth == 1 else { return .rejected }
            status = "Active"
        }
        let (expires, expiryUnknown) = expiry(ui["exp_date"])
        return .info(AccountInfo(
            status: status,
            expiresAt: expires,
            activeConnections: ui["active_cons"]?.intValue,
            maxConnections: ui["max_connections"]?.intValue,
            isTrial: ui["is_trial"]?.boolValue ?? false,
            createdAt: ui["created_at"].flatMap(date),
            expiryUnknown: expiryUnknown ? true : nil))
    }

    /// Missing, empty, "null", zero and negative all mean "unlimited". Anything else that can't be read is unknown.
    private static func expiry(_ v: LenientValue?) -> (Date?, unknown: Bool) {
        guard let v, let text = v.stringValue?.trimmingCharacters(in: .whitespaces),
              !text.isEmpty, text.lowercased() != "null" else { return (nil, false) }
        if let n = v.intValue, n <= 0 { return (nil, false) }
        let d = date(v)
        return (d, d == nil)
    }

    private static let lastSensibleSecond = 253_402_300_799   // end of year 9999

    /// Unix seconds, or a UTC "2027-01-31" / "2027-01-31 12:00:00" text date.
    private static func date(_ v: LenientValue) -> Date? {
        if let n = v.intValue {
            return n > 0 && n <= lastSensibleSecond ? Date(timeIntervalSince1970: TimeInterval(n)) : nil
        }
        guard let text = v.stringValue?.trimmingCharacters(in: .whitespaces) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.isLenient = false
        for format in ["yyyy-MM-dd", "yyyy-MM-dd HH:mm:ss"] {
            f.dateFormat = format
            if let d = f.date(from: text), d.timeIntervalSince1970 > 0 { return d }
        }
        return nil
    }
}
