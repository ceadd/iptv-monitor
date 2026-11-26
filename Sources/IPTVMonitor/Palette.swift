import AppKit
import SwiftUI

/// Colors from the original dashboard, with light and dark variants.
enum Palette {
    private static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
                           green: CGFloat((hex >> 8) & 0xff) / 255,
                           blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        })
    }

    static let background = dyn(0xf5f6f8, 0x0f1216)
    static let card = dyn(0xffffff, 0x1a1e24)
    static let border = dyn(0xe5e7eb, 0x2a3038)
    static let border2 = dyn(0xd1d5db, 0x39414c)
    static let footLine = dyn(0xf3f4f6, 0x242a31)
    static let muted = dyn(0x6b7280, 0x98a1ab)
    static let dim = dyn(0x9ca3af, 0x6b7480)
    static let accent = dyn(0x2563eb, 0x4d8dff)
    static let good = dyn(0x166534, 0x3ecf6f)
    static let warn = dyn(0xb45309, 0xd9b64a)
    static let bad = dyn(0xb91c1c, 0xff6b6b)

    static let activeBg = dyn(0xdcfce7, 0x0f2e1c), activeFg = dyn(0x166534, 0x4ade80)
    static let expiredBg = dyn(0xfee2e2, 0x33181a), expiredFg = dyn(0x991b1b, 0xf87171)
    static let problemBg = dyn(0xfef3c7, 0x332a12), problemFg = dyn(0x92400e, 0xe5b955)
    static let unknownBg = dyn(0xe5e7eb, 0x2a3038), unknownFg = dyn(0x374151, 0xc5ccd4)
    static let checkingBg = dyn(0xdbeafe, 0x132844), checkingFg = dyn(0x1e40af, 0x7fb0ff)
    static let errBg = dyn(0xfef2f2, 0x2a1618), errBorder = dyn(0xfecaca, 0x5b2a2e), errFg = dyn(0x7f1d1d, 0xf2b8bb)
}
