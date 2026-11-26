import AppKit
import Observation

/// UI state shared between menu commands and the window.
@MainActor @Observable
public final class UIState {
    public var form: FormTarget?
    /// The account whose recent-activity popover is open, if any.
    public var activityAccount: UUID?
    /// Re-opens the main window after it was closed (set by the window itself on first appearance).
    @ObservationIgnored public var openMainWindow: (() -> Void)?
    public init() {}
}

public struct FormTarget: Identifiable, Equatable {
    public let id = UUID()
    public let accountID: UUID?   // nil = add
    public init(accountID: UUID?) { self.accountID = accountID }
}

public enum Appearance {
    public static let key = "appearance"
    @MainActor public static func apply(_ value: String) {
        switch value {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}
