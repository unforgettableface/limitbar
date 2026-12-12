import LimitBarKit
import SwiftUI

/// Text colours for the glass panel: near-black and near-white with a cool cast, and each
/// provider in its own colour, dark or light enough to read on the glass.
enum Ink {
    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
    static let main = pair(0x1B2436, 0xFFFFFF)
    static let detail = pair(0x4A566C, 0xD5DDEA)
    static let faint = pair(0x5F6B81, 0xB7C2D4)

    static let hot = pair(0xD0122B, 0xFFA3A8)

    static func vendor(_ v: Vendor) -> Color {
        switch v {
        case .claude, .duet: return pair(0xB8431C, 0xFFB08F)
        case .codex: return pair(0x00704F, 0x7CF0C0)
        case .gemini, .geminiApp: return pair(0x4A3FD0, 0xB9B4FF)
        case .grok: return pair(0x2B3F55, 0xDCE8F2)
        case .muse: return pair(0x0A5FD6, 0x8CC8FF)
        case .devin: return pair(0x00707F, 0x7FE9F2)
        }
    }

    /// Buttons, the selected tab and other things to press.
    static let accent = pair(0x1F5FE0, 0xBFDBFF)

    /// The colour that glows through a provider's card.
    static func bloom(_ v: Vendor) -> Color {
        switch v {
        case .claude, .duet: return Color(red: 1, green: 0.60, blue: 0.36)
        case .codex: return Color(red: 0.25, green: 0.86, blue: 0.70)
        case .gemini, .geminiApp: return Color(red: 0.48, green: 0.55, blue: 1)
        case .grok: return Color(red: 0.62, green: 0.72, blue: 0.86)
        case .muse: return Color(red: 0.25, green: 0.68, blue: 1)
        case .devin: return Color(red: 0.2, green: 0.82, blue: 0.92)
        }
    }
}
