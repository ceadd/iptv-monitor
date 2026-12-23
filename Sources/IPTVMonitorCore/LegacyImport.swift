import Foundation

/// One-time migration from the old Python app's `iptv_monitor_data.json` (millisecond timestamps, plain-text passwords).
public enum LegacyImporter {
    public static let legacyFileName = "iptv_monitor_data.json"
    public static let importedFileName = "iptv_monitor_data.imported.json"

    private struct LegacyAccount: Decodable {
        struct Last: Decodable {
            let ok: Bool?
            let status: String?
            let exp: Double?
            let cons: Int?
            let maxCons: Int?
            let trial: Bool?
            let latency: Int?
            let checkedAt: Double?
        }
        struct Session: Decodable { let start: Double; let end: Double; let peak: Int? }
        let name: String?
        let url: String
        let user: String
        let pass: String
        let qr: String?
        let last: Last?
        let sessions: [Session]?
    }

    /// Runs only when `accounts.json` is absent and the legacy file exists. Returns the number imported, or nil.
    public static func importIfNeeded(directory: URL, secrets: SecretStore) throws -> Int? {
        let store = AccountStore(directory: directory)
        let legacyURL = directory.appendingPathComponent(legacyFileName)
        guard !store.exists, let data = try? Data(contentsOf: legacyURL) else { return nil }
        let legacy = try JSONDecoder().decode([LegacyAccount].self, from: data)

        func date(_ ms: Double) -> Date { Date(timeIntervalSince1970: ms / 1000) }

        var accounts: [Account] = []
        for l in legacy {
            var a = Account(
                name: (l.name?.isEmpty == false) ? l.name! : URLBuilder.displayHost(l.url),
                url: l.url, username: l.user,
                customizeLink: l.qr.flatMap { URLBuilder.normalizeLink($0) })
            if let last = l.last, last.ok == true, let checked = last.checkedAt {
                a.lastGood = Snapshot(
                    info: AccountInfo(status: last.status ?? "Unknown", expiresAt: last.exp.map(date),
                                      activeConnections: last.cons, maxConnections: last.maxCons,
                                      isTrial: last.trial ?? false),
                    latencyMs: last.latency ?? 0, checkedAt: date(checked))
                a.lastAttemptAt = date(checked)
            }
            a.sessions = (l.sessions ?? []).prefix(Account.maxSessions).map {
                ActivitySession(start: date($0.start), end: date($0.end), peak: $0.peak ?? 1)
            }
            try secrets.setPassword(l.pass, for: a.id)
            accounts.append(a)
        }
        try store.save(accounts)
        let importedURL = directory.appendingPathComponent(importedFileName)
        try? FileManager.default.removeItem(at: importedURL)
        try FileManager.default.moveItem(at: legacyURL, to: importedURL)
        return accounts.count
    }

    /// Removes the plain-text passwords from the renamed old file, keeping everything else in it.
    /// Call only once the passwords are known to be in the Keychain. Returns true if it changed the file.
    /// Does nothing if a damaged account list was ever set aside: this file may then be the only full copy.
    @discardableResult
    static func removePasswords(directory: URL) throws -> Bool {
        let url = directory.appendingPathComponent(importedFileName)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        guard names.contains(importedFileName), !names.contains(where: { $0.hasPrefix("accounts.corrupt-") }),
              var entries = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]],
              entries.contains(where: { $0["pass"] != nil }) else { return false }
        for i in entries.indices { entries[i]["pass"] = nil }
        try JSONSerialization.data(withJSONObject: entries, options: [.prettyPrinted, .sortedKeys]).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return true
    }
}
