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

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(accountID == nil ? "Add Xtream account" : "Edit account").font(.headline)
            Form {
                TextField("Label", text: $name, prompt: Text("e.g. Service A"))
                TextField("Server URL", text: $url, prompt: Text("http://host.example:8080"))
                TextField("Username", text: $username)
                    .textContentType(.username).autocorrectionDisabled()
                SecureField("Password", text: $password)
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
                Button("Save & Check", action: save).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let id = accountID, let a = monitor.accounts.first(where: { $0.id == id }) else { return }
        name = a.name
        url = a.url
        username = a.username
        password = monitor.password(for: id) ?? ""
        link = a.customizeLink ?? ""
        agent = a.userAgent ?? ""
    }

    private func save() {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty, !user.isEmpty, !password.isEmpty else {
            error = "Server URL, username and password are required."
            return
        }
        guard !URLBuilder.candidateBases(u).isEmpty, URLBuilder.loginURL(base: URLBuilder.candidateBases(u)[0], username: "x", password: "x") != nil else {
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
                try monitor.update(existing, name: name, url: u, username: user, password: password, customizeLink: normalized, userAgent: agent)
                id = existing
            } else {
                id = try monitor.add(name: name, url: u, username: user, password: password, customizeLink: normalized, userAgent: agent)
            }
            dismiss()
            Task { await monitor.refresh(id) }
        } catch {
            self.error = "Couldn't save the password to your Keychain: \(error)"
        }
    }
}
