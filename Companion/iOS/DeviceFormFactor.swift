import CoreGraphics
import Foundation

/// Live or overridden hinge state for foldable devices (e.g., iPhone Duo).
enum HingePosture: String, Equatable, Sendable {
    case unknown
    case closed
    case partiallyOpen
    case fullyOpen
}

/// Disjoint presentation families for `LimitBarCompanion`.
/// Candybar iPhones always stay on `.phoneStandard` so existing single-column behavior and UI tests never regress.
enum RoomiesFormFactor: String, Equatable, Sendable {
    case phoneStandard
    case duoCover
    case duoBook
    case duoTent
    case padRegular

    enum DeviceIdiom: Equatable, Sendable {
        case phone
        case pad
    }

    /// Pure geometry + hinge classifier (unit-tested in `LimitBarCompanionTests`).
    static func classify(
        idiom: DeviceIdiom,
        containerSize: CGSize,
        hingeStatus: HingePosture = .unknown,
        divisionRect: CGRect? = nil,
        forceDeskStand: Bool = false,
        debugOverride: String? = nil
    ) -> RoomiesFormFactor {
        #if DEBUG
        if let raw = debugOverride?.lowercased() {
            switch raw {
            case "cover": return .duoCover
            case "book": return .duoBook
            case "tent", "stand": return .duoTent
            case "phone": return .phoneStandard
            case "pad": return .padRegular
            default: break
            }
        }
        #endif

        let width = max(0, containerSize.width)
        let height = max(0, containerSize.height)
        let minDim = min(width, height)
        let maxDim = max(width, height)

        if idiom == .pad {
            return width >= 680 ? .padRegular : .phoneStandard
        }

        // Foldable phone postures (iPhone Duo: cover 466×678 pt, unfolded book 951×669 pt).
        // Every candybar iPhone has min(w, h) <= 440 pt, so these thresholds never misclassify them.
        if forceDeskStand || hingeStatus == .partiallyOpen {
            return .duoTent
        }
        if divisionRect != nil || hingeStatus == .fullyOpen || minDim >= 600 {
            return .duoBook
        }
        if minDim >= 455 && minDim < 600 && maxDim <= 720 {
            return .duoCover
        }
        return .phoneStandard
    }
}

/// Computes crease-safe left/right leaf frames so no card, ring, or label ever straddles a fold crease.
struct DuoBookLayout: Equatable, Sendable {
    var leftLeaf: CGRect
    var rightLeaf: CGRect
    var spineFrame: CGRect
    var hasPhysicalCrease: Bool

    static func splitRects(container: CGSize, divisionRect: CGRect?, defaultSpineWidth: CGFloat = 20) -> DuoBookLayout {
        let width = max(0, container.width)
        let height = max(0, container.height)

        if let div = divisionRect, div.width > 0, div.minX > 120, div.maxX < width - 120 {
            let safeSpine = CGRect(
                x: max(0, div.minX),
                y: 0,
                width: min(width - max(0, div.minX), max(div.width, 8)),
                height: height
            )
            let left = CGRect(x: 0, y: 0, width: max(0, safeSpine.minX), height: height)
            let right = CGRect(x: safeSpine.maxX, y: 0, width: max(0, width - safeSpine.maxX), height: height)
            return DuoBookLayout(leftLeaf: left, rightLeaf: right, spineFrame: safeSpine, hasPhysicalCrease: true)
        }

        let spineW = min(defaultSpineWidth, width * 0.08)
        let spineX = (width - spineW) / 2
        let spine = CGRect(x: spineX, y: 0, width: spineW, height: height)
        let left = CGRect(x: 0, y: 0, width: max(0, spine.minX), height: height)
        let right = CGRect(x: spine.maxX, y: 0, width: max(0, width - spine.maxX), height: height)
        return DuoBookLayout(leftLeaf: left, rightLeaf: right, spineFrame: spine, hasPhysicalCrease: false)
    }
}
