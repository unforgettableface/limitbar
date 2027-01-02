import LimitBarKit
import SwiftUI

/// High-contrast ink tokens calibrated for both native Liquid Glass and Solid panels
/// across Light and Dark appearances over plain and busy backgrounds.
enum Ink {
    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }

    static let main = pair(0x141A26, 0xF8FAFC)
    static let detail = pair(0x424D61, 0xC7D1E0)
    static let faint = pair(0x5A6578, 0x99A5B8)
    static let hot = pair(0xC81E2B, 0xFF8F96)
    /// Interactive actions (+ Reset, Add a banked reset, focused accents).
    static let accent = pair(0x1A56DB, 0x8AB8FF)

    /// Brand accents for progress bars and vendor emphasis.
    static func vendor(_ v: Vendor) -> Color {
        switch v {
        case .claude, .duet: return pair(0xC4562D, 0xE89270)
        case .codex: return pair(0x107D5C, 0x5AD2A4)
        case .gemini, .geminiApp: return pair(0x4A54D6, 0x9CA4FF)
        case .grok: return pair(0x3A4A5E, 0xD2DDE9)
        case .grokBot: return pair(0x6D28D9, 0xC4B5FD)
        case .copilot: return pair(0x2F6FEB, 0x79C0FF)
        case .kiro: return pair(0x7C3AED, 0xB794F4)
        case .amp: return pair(0xE11D48, 0xFDA4AF)
        case .cursor: return pair(0x0D9488, 0x5EEAD4)
        case .openRouter: return pair(0x4F46E5, 0xA5B4FC)
        case .muse: return pair(0x0E67DE, 0x76B9FF)
        case .devin: return pair(0x0A7A89, 0x6AD9E6)
        case .hark: return pair(0x5A6578, 0x99A5B8)
        }
    }
}
