import IPTVMonitorCore
import SwiftUI

public struct AccountForm: View {
    let accountID: UUID?
    public init(accountID: UUID?) { self.accountID = accountID }
    @Environment(Monitor.self) private var monitor
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var url = ""
    @State private var username = ""
    @State private var password = ""
    @State private var link = ""
    @State private var agent = ""
    @State private var error: String?
    @State private var loaded = false
    /// The saved password as read from the Keychain; nil while reading, or when there is none.
    @State private var savedPassword: String?
    @State private var readingPassword = false
    @State private var saving = false

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(accountID == nil ? "Add Xtream account" : "Edit account").font(.headline)
            Form {
                TextField("Label", text: $name, prompt: Text("e.g. Service A"))
                TextField("Server URL", text: $url, prompt: Text("http://host.example:8080"))
                TextField("Username", text: $username)
                    .textContentType(.username).autocorrectionDisabled()
                SecureField("Password", text: $password, prompt: readingPassword ? Text("Reading from your Keychain…") : nil)
                    .textContentType(.password)
                TextField("Customize link", text: $link, prompt: Text("Optional — only if your provider gives one"))
                TextField("User-agent", text: $agent, prompt: Text("Default: \(monitor.userAgent)"))
                    .autocorrectionDisabled()
                Text("Only needed if this provider requires a specific player.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .formStyle(.columns)

            if let error {
                Text(error).font(.callout).foregroundStyle(Palette.bad)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save & Check") { Task { await save() } }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(saving)
            }
        }
        .padding(20)
        .frame(width: 520)
        .task { await load() }
    }

    private func load() async {
        guard !loaded else { return }
        loaded = true
        guard let id = accountID, let a = monitor.accounts.first(where: { $0.id == id }) else { return }
        name = a.name
        url = a.url
        username = a.username
        link = a.customizeLink ?? ""
        agent = a.userAgent ?? ""
        readingPassword = true
        savedPassword = await monitor.password(for: id)
        readingPassword = false
        if password.isEmpty { password = savedPassword ?? "" }   // unless something was typed meanwhile
    }

    private func save() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        // Not changed, or the saved one is still being read: keep what's in the Keychain.
        let keepPassword = accountID != nil && (password.isEmpty ? readingPassword : password == savedPassword)
        guard !u.isEmpty, !user.isEmpty, keepPassword || !password.isEmpty else {
            error = "Server URL, username and password are required."
            return
        }
        guard let base = URLBuilder.candidateBases(u).first, URLBuilder.loginURL(base: base, username: "x", password: "x") != nil else {
            error = "The server URL doesn't look valid."
            return
        }
        let trimmedLink = link.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = URLBuilder.normalizeLink(trimmedLink)
        if !trimmedLink.isEmpty && normalized == nil {
            error = "The customize link must be a web address (https://…)."
            return
        }
        do {
            let id: UUID
            if let existing = accountID {
                try await monitor.update(existing, name: name, url: u, username: user, password: keepPassword ? nil : password, customizeLink: normalized, userAgent: agent)
                id = existing
            } else {
                id = try monitor.add(name: name, url: u, username: user, password: password, customizeLink: normalized, userAgent: agent)
            }
            dismiss()
            Task { await monitor.refresh(id) }
        } catch let e as MonitorError {
            self.error = e.localizedDescription
        } catch {
            self.error = "Couldn't save the password to your Keychain: \(error)"
        }
    }
}
