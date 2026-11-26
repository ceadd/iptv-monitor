import IPTVMonitorCore
import SwiftUI

/// Dialog shown when a newer version is available (or an install failed).
public struct UpdateSheet: View {
    @Environment(Updater.self) private var updater
    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    if let r = updater.available {
                        Text("IPTV Monitor \(r.version) is available").font(.headline)
                    } else {
                        Text("Update").font(.headline)
                    }
                    Text("You have version \(AppInfo.version). Your accounts and settings are kept.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            if let notes = updater.available?.notes, !notes.isEmpty {
                ScrollView {
                    Text(Self.render(notes))
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(10)
                }
                .frame(height: 170)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }

            switch updater.state {
            case .downloading:
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Downloading…") }.font(.callout)
            case .installing:
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Installing — the app will relaunch…") }.font(.callout)
            case .failed(let msg):
                Label(msg, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Palette.bad)
                    .fixedSize(horizontal: false, vertical: true)
            default:
                EmptyView()
            }

            HStack {
                Button("View on GitHub") { updater.openReleasePage() }
                    .disabled(updater.available == nil)
                Spacer()
                Button("Later") { updater.dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(updater.isBusy)
                Button("Install & Relaunch") { Task { await updater.install() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(updater.available == nil || updater.isBusy)
            }
        }
        .padding(20)
        .frame(width: 480)
        .interactiveDismissDisabled(updater.isBusy)
    }

    /// Release notes are Markdown; show them with basic formatting and readable headings/bullets.
    static func render(_ md: String) -> AttributedString {
        let cleaned = md.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var l = String(line)
            if l.hasPrefix("#") { l = "**" + l.drop(while: { $0 == "#" || $0 == " " }) + "**" }
            if l.hasPrefix("- ") || l.hasPrefix("* ") { l = "• " + l.dropFirst(2) }
            return l
        }.joined(separator: "\n")
        return (try? AttributedString(markdown: cleaned, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(md)
    }
}

/// Slim banner at the top of the dashboard while an update is available.
struct UpdateBanner: View {
    @Environment(Updater.self) private var updater

    var body: some View {
        if let r = updater.available {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(Palette.accent)
                Text("IPTV Monitor \(r.version) is available.").font(.callout.weight(.medium))
                Spacer()
                Button("Update…") { updater.showPrompt = true }
                    .buttonStyle(.borderedProminent).controlSize(.small)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Palette.checkingBg, in: RoundedRectangle(cornerRadius: 10))
        }
    }
}
