import LimitBarKit
import SwiftUI

// MARK: - Brand colors matching Mac panel (pure SwiftUI, cross-platform)

extension Color {
    static let roomClaude = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
    static let roomCodex = Color(red: 0x45 / 255, green: 0xA8 / 255, blue: 0x82 / 255)
    static let roomCopilot = Color(red: 0x2F / 255, green: 0x6F / 255, blue: 0xEB / 255)
    static let roomKiro = Color(red: 0x7C / 255, green: 0x3A / 255, blue: 0xED / 255)
    static let roomGrokBot = Color(red: 0x6D / 255, green: 0x28 / 255, blue: 0xD9 / 255)
    static let roomAmp = Color(red: 0xE1 / 255, green: 0x1D / 255, blue: 0x48 / 255)
    static let roomCursor = Color(red: 0x0D / 255, green: 0x94 / 255, blue: 0x88 / 255)
    static let roomOpenRouter = Color(red: 0x4F / 255, green: 0x46 / 255, blue: 0xE5 / 255)
    static let roomHot = Color.red
    static let roomGeminiGradient = LinearGradient(
        colors: [
            Color(red: 0x3D / 255, green: 0x8B / 255, blue: 1.0),
            Color(red: 0xB0 / 255, green: 0x6B / 255, blue: 0xDB / 255),
        ],
        startPoint: .leading,
        endPoint: .trailing
    )
}

/// 4-color readiness status dot: white (far), green (ok time), yellow (get ready), red (use now).
struct RoomReadinessDot: View {
    let readiness: BankedReset.Readiness
    var size: CGFloat = 8.5
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let fill: Color = switch readiness {
        case .far: Color.white
        case .goodTime: Color.green
        case .getReady: Color.yellow
        case .useNow: Color.roomHot
        }
        Circle()
            .fill(fill)
            .overlay(
                Circle()
                    .strokeBorder(
                        readiness == .far
                            ? Color.black.opacity(0.26)
                            : Color.white.opacity(dark ? 0.26 : 0.20),
                        lineWidth: 0.65
                    )
            )
            .shadow(color: readiness == .useNow ? Color.roomHot.opacity(0.45) : Color.black.opacity(0.14),
                    radius: readiness == .useNow ? 3 : 1, y: 0.5)
            .frame(width: size, height: size)
            .accessibilityLabel(readiness.accessibilityDescription)
    }
}

/// Crisp brand vector marks matching the Mac panel (all 11 providers).
struct RoomVendorMark: View {
    let id: ProviderID
    var size: CGFloat = 20

    var body: some View {
        Group {
            switch id.vendorID {
            case .claude, .duet:
                Image("mark-claude")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomClaude)
            case .codex:
                Image("mark-openai")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.primary)
            case .gemini:
                Image("mark-gemini")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomGeminiGradient)
            case .geminiApp:
                Image("mark-gemini-app")
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
            case .grok:
                Image("mark-xai")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.primary)
            case .grokBot:
                Image("mark-grokbot")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomGrokBot)
            case .copilot:
                Image("mark-copilot")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomCopilot)
            case .kiro:
                Image("mark-kiro")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomKiro)
            case .amp:
                Image("mark-amp")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomAmp)
            case .cursor:
                Image("mark-cursor")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomCursor)
            case .openRouter:
                Image("mark-openrouter")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.roomOpenRouter)
            case .muse:
                Image("mark-muse")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.primary)
            case .hark:
                Image(systemName: "waveform.bubble")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.secondary)
            case .devin:
                Image("mark-devin")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.primary)
            default:
                Image(systemName: "sparkles")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.primary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Liquid Glass progress track styled in each provider's Mac brand color (red when >= 90%).
struct RoomQuotaTrack: View {
    let fraction: Double
    let providerID: ProviderID
    let hot: Bool
    var height: CGFloat = 6
    var dimmed: Bool = false

    var body: some View {
        GeometryReader { g in
            let clamped = min(1, max(0, fraction))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.14))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                    )
                fillView
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.38), Color.clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.5
                            )
                    )
                    .frame(width: max(clamped > 0 ? height : 0, g.size.width * clamped))
                    .opacity(dimmed ? 0.45 : 1.0)
                    .animation(.spring(response: 0.36, dampingFraction: 0.68), value: clamped)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var fillView: some View {
        if hot {
            Capsule().fill(Color.roomHot)
        } else {
            switch providerID {
            case .claude, .duet: Capsule().fill(Color.roomClaude)
            case .gemini, .geminiApp: Capsule().fill(Color.roomGeminiGradient)
            case .codex: Capsule().fill(Color.roomCodex)
            case .copilot: Capsule().fill(Color.roomCopilot)
            case .kiro: Capsule().fill(Color.roomKiro)
            case .grokBot: Capsule().fill(Color.roomGrokBot)
            case .amp: Capsule().fill(Color.roomAmp)
            case .cursor: Capsule().fill(Color.roomCursor)
            case .openRouter: Capsule().fill(Color.roomOpenRouter)
            default: Capsule().fill(Color.accentColor)
            }
        }
    }
}
