import IPTVMonitorCore
import IPTVMonitorUI
import SwiftUI

@main
struct IPTVMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var app

    var body: some Scene {
        Window("IPTV Monitor", id: "main") {
            ContentView()
                .environment(app.monitor)
                .environment(app.ui)
                .frame(minWidth: 400, minHeight: 360)
        }
        .defaultSize(width: 1100, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Account…") { app.ui.form = FormTarget(accountID: nil) }
                    .keyboardShortcut("n")
                Button("Refresh All") { Task { await app.monitor.refreshAll() } }
                    .keyboardShortcut("r")
                    .disabled(app.monitor.isRefreshingAll || app.monitor.accounts.isEmpty)
            }
        }

        Settings {
            SettingsView().environment(app.monitor)
        }
    }
}
