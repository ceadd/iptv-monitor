import AppKit
import IPTVMonitorCore
import SwiftUI

public struct SettingsView: View {
    public init() {}
    @Environment(Monitor.self) private var monitor
    @AppStorage(Appearance.key) private var appearance = "system"
    @State private var agentDraft = ""

    private func commitAgent() {
        monitor.userAgent = agentDraft
        agentDraft = monitor.userAgent
    }

    public var body: some View {
        @Bindable var monitor = monitor
        Form {
            Section {
                Stepper(value: $monitor.intervalMinutes, in: Monitor.intervalRange, step: 5) {
                    HStack {
                        Text("Check every")
                        TextField("", value: $monitor.intervalMinutes, format: .number)
                            .frame(width: 60)
                            .multilineTextAlignment(.trailing)
                        Text("minutes")
                    }
                }
                Text("Checks keep running while the app is open — even when the window is minimized or closed. Quit (⌘Q) to stop.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("User-agent") {
                    TextField("", text: $agentDraft, prompt: Text(AppInfo.userAgent))
                        .labelsHidden()
                        .font(.system(.body, design: .monospaced))
                        .onSubmit(commitAgent)
                        .onChange(of: agentDraft) { _, v in
                            if !v.trimmingCharacters(in: .whitespaces).isEmpty { monitor.userAgent = v }
                        }
                }
                HStack(alignment: .top) {
                    Text("Sent with every check so providers see a normal player. Leave blank for the default (VLC). You can also set one per account in Edit.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset to VLC") { agentDraft = AppInfo.userAgent; commitAgent() }
                        .controlSize(.small)
                        .disabled(monitor.userAgent == AppInfo.userAgent)
                }
            }
            Section {
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
                .onChange(of: appearance) { _, v in Appearance.apply(v) }
            }
            Section {
                LabeledContent("Data folder") {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([AccountStore.defaultDirectory])
                    }
                }
                Text("Account details are saved in Application Support › IPTV Monitor. Passwords are stored in your macOS Keychain.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { agentDraft = monitor.userAgent }
        .onDisappear(perform: commitAgent)
        .frame(width: 500)
        .fixedSize()
    }
}
