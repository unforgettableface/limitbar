#if os(iOS)
import SwiftUI
import UIKit

/// Live foldable posture state observed via UIKit `UIHingeInteraction` and `UIView.reservedRegions(kind: .division)` on iOS 27.1+.
@MainActor
final class DuoPostureState: ObservableObject {
    @Published var hingeStatus: HingePosture = .unknown
    @Published var hingeAngleRadians: CGFloat? = nil
    @Published var divisionRect: CGRect? = nil
    @Published var occlusionRects: [CGRect] = []
    @Published var forceDeskStand: Bool = false

    static var debugOverride: String? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "-RoomiesDuoPosture"), idx + 1 < args.count {
            return args[idx + 1]
        }
        #endif
        return nil
    }

    static var debugExactFrame: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-RoomiesDuoExactFrame")
        #else
        return false
        #endif
    }
}

/// Invisible view-hierarchy probe that observes hinge updates and crease/division reserved regions
/// without blocking touch events or forcing UIKit layout constraints on SwiftUI.
struct DuoPostureProbe: UIViewRepresentable {
    @ObservedObject var posture: DuoPostureState

    func makeUIView(context: Context) -> ProbeUIView {
        let view = ProbeUIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.onUpdate = { status, angle, division, occlusions in
            DispatchQueue.main.async {
                if posture.hingeStatus != status { posture.hingeStatus = status }
                if posture.hingeAngleRadians != angle { posture.hingeAngleRadians = angle }
                if posture.divisionRect != division { posture.divisionRect = division }
                if posture.occlusionRects != occlusions { posture.occlusionRects = occlusions }
            }
        }
        return view
    }

    func updateUIView(_ uiView: ProbeUIView, context: Context) {}

    final class ProbeUIView: UIView {
        var onUpdate: ((HingePosture, CGFloat?, CGRect?, [CGRect]) -> Void)?
        private var currentStatus: HingePosture = .unknown
        private var currentAngle: CGFloat?
        private var installedHinge = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            installHingeIfAvailable()
            reportRegions()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            reportRegions()
        }

        private func installHingeIfAvailable() {
            guard !installedHinge else { return }
            installedHinge = true
            if #available(iOS 27.1, *) {
                let interaction = UIHingeInteraction { [weak self] _, update in
                    guard let self else { return }
                    guard let hinge = update.hinge else {
                        self.currentStatus = .unknown
                        self.currentAngle = nil
                        self.reportRegions()
                        return
                    }
                    switch hinge.status {
                    case .closed: self.currentStatus = .closed
                    case .partiallyOpen: self.currentStatus = .partiallyOpen
                    case .fullyOpen: self.currentStatus = .fullyOpen
                    default: self.currentStatus = .unknown
                    }
                    self.currentAngle = hinge.angle
                    self.reportRegions()
                }
                addInteraction(interaction)
            }
        }

        private func reportRegions() {
            var division: CGRect?
            var occlusions: [CGRect] = []
            if #available(iOS 27.1, *) {
                division = reservedRegions(kind: .division).first(where: { $0.isActive })?.frame
                occlusions = reservedRegions(kind: .occlusion).filter(\.isActive).map(\.frame)
            }
            onUpdate?(currentStatus, currentAngle, division, occlusions)
        }
    }
}

/// Top-level adaptive router: keeps `.phoneStandard` on the exact unmodified `DashboardView`,
/// while routing iPad to `PadWorkspaceView` and foldable iPhone Duo to `DuoWorkspaceView`.
struct AdaptiveRootView: View {
    @EnvironmentObject private var store: CompanionStore
    @StateObject private var posture = DuoPostureState()

    var body: some View {
        GeometryReader { geo in
            let idiom: RoomiesFormFactor.DeviceIdiom = UIDevice.current.userInterfaceIdiom == .pad ? .pad : .phone
            let formFactor = RoomiesFormFactor.classify(
                idiom: idiom,
                containerSize: geo.size,
                hingeStatus: posture.hingeStatus,
                divisionRect: posture.divisionRect,
                forceDeskStand: posture.forceDeskStand,
                debugOverride: DuoPostureState.debugOverride
            )

            ZStack {
                if DuoPostureState.debugExactFrame && (formFactor == .duoCover || formFactor == .duoBook || formFactor == .duoTent) {
                    let targetSize: CGSize = formFactor == .duoCover
                        ? CGSize(width: 466, height: 678)
                        : CGSize(width: 951, height: 669)
                    let shape: UnevenRoundedRectangle = formFactor == .duoCover
                        ? UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 8, bottomTrailingRadius: 44, topTrailingRadius: 44, style: .continuous)
                        : UnevenRoundedRectangle(topLeadingRadius: 44, bottomLeadingRadius: 44, bottomTrailingRadius: 44, topTrailingRadius: 44, style: .continuous)
                    let fitScale = min(1.0, min((geo.size.width - 16) / targetSize.width, (geo.size.height - 16) / targetSize.height))

                    ZStack {
                        Color(red: 0.03, green: 0.04, blue: 0.07)
                            .ignoresSafeArea()

                        Group {
                            switch formFactor {
                            case .duoCover:
                                DuoCoverWorkspaceView(onEnterTent: { posture.forceDeskStand = true })
                            case .duoBook:
                                DuoBookWorkspaceView(
                                    containerSize: targetSize,
                                    divisionRect: posture.divisionRect,
                                    onEnterTent: { posture.forceDeskStand = true }
                                )
                            case .duoTent:
                                DuoTentWorkspaceView(
                                    hingeAngleRadians: posture.hingeAngleRadians,
                                    onExitTent: { posture.forceDeskStand = false }
                                )
                            default:
                                EmptyView()
                            }
                        }
                        .frame(width: targetSize.width, height: targetSize.height)
                        .clipShape(shape)
                        .overlay(shape.strokeBorder(Color.white.opacity(0.22), lineWidth: 1.5))
                        .shadow(color: Color.black.opacity(0.55), radius: 28, y: 12)
                        .scaleEffect(fitScale)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    switch formFactor {
                    case .phoneStandard:
                        DashboardView()
                    case .padRegular:
                        PadWorkspaceView()
                    case .duoCover:
                        DuoCoverWorkspaceView(onEnterTent: { posture.forceDeskStand = true })
                    case .duoBook:
                        DuoBookWorkspaceView(
                            containerSize: geo.size,
                            divisionRect: posture.divisionRect,
                            onEnterTent: { posture.forceDeskStand = true }
                        )
                    case .duoTent:
                        DuoTentWorkspaceView(
                            hingeAngleRadians: posture.hingeAngleRadians,
                            onExitTent: { posture.forceDeskStand = false }
                        )
                    }
                }

                DuoPostureProbe(posture: posture)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}
#endif
