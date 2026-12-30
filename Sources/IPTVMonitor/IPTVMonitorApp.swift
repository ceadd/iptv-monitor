import AppKit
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
                .environment(app.updater)
                .frame(minWidth: 400, minHeight: 360)
        }
        .defaultSize(width: 1100, height: 760)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    Task {
                        await app.updater.check(userInitiated: true)
                        if case .upToDate = app.updater.state { UpdateAlerts.upToDate() }
                        if case .failed(let msg) = app.updater.state { UpdateAlerts.failed(msg) }
                    }
                }
                .disabled(app.updater.isBusy)
            }
            CommandGroup(replacing: .newItem) {
                Button("Add Account…") { app.showMainWindow(); app.ui.form = FormTarget(accountID: nil) }
                    .keyboardShortcut("n")
                Button("Refresh All") { Task { await app.monitor.refreshAll() } }
                    .keyboardShortcut("r")
                    .disabled(app.monitor.isRefreshingAll || app.monitor.accounts.isEmpty)
            }
        }

        Settings {
            SettingsView().environment(app.monitor).environment(app.updater)
        }
    }
}

/// Simple alerts for a menu-initiated check that found nothing (the update dialog covers the other case).
@MainActor enum UpdateAlerts {
    static func upToDate() {
        let a = NSAlert()
        a.messageText = "You're up to date"
        a.informativeText = "IPTV Monitor \(AppInfo.version) is the latest version."
        show(a)
    }
    static func failed(_ msg: String) {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = "Couldn't check for updates"
        a.informativeText = msg
        show(a)
    }

    /// Run from the run loop, not straight from a task: an open alert would hold up every other task,
    /// including the account checks, until it's closed.
    private static func show(_ a: NSAlert) {
        a.window.preventsApplicationTerminationWhenModal = false
        RunLoop.main.perform { MainActor.assumeIsolated { _ = a.runModal() } }
    }
}
