import Foundation

/// A visible fraction of a chart's full axis. Fractional ranges survive catalog refreshes
/// and never reinterpret a price as a score or reuse another chart's coordinate system.
public struct ChartAxisRange: Codable, Equatable, Sendable {
    public private(set) var start: Double
    public private(set) var span: Double

    public init(start: Double = 0, span: Double = 1) {
        self.span = span.isFinite ? min(1, max(1.0 / 32, span)) : 1
        self.start = start.isFinite ? min(1 - self.span, max(0, start)) : 0
    }

    private enum CodingKeys: String, CodingKey { case start, span }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(start: try container.decode(Double.self, forKey: .start),
                  span: try container.decode(Double.self, forKey: .span))
    }

    public func visible(in domain: ClosedRange<Double>) -> ClosedRange<Double> {
        let width = domain.upperBound - domain.lowerBound
        return (domain.lowerBound + start * width)...(domain.lowerBound + (start + span) * width)
    }

    /// A positive translation drags the contents toward increasing axis coordinates.
    public func transformed(scale: Double, anchor: Double, translation: Double = 0) -> Self {
        guard scale.isFinite, scale > 0, anchor.isFinite, translation.isFinite else { return self }
        let newSpan = min(1, max(1.0 / 32, span / scale))
        let position = min(1, max(0, anchor))
        return Self(start: start + (span - newSpan) * position - translation * newSpan, span: newSpan)
    }
}

public struct ChartViewport: Codable, Equatable, Sendable {
    public var x: ChartAxisRange
    public var y: ChartAxisRange

    public init(x: ChartAxisRange = .init(), y: ChartAxisRange = .init()) {
        self.x = x
        self.y = y
    }
}
