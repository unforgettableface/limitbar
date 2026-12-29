import Foundation
import LimitBarKit
import Testing

struct ChartViewportTests {
    @Test func zoomAndPanKeepAxesIndependentAndClampToFullRange() {
        let full = ChartViewport()
        var viewport = full
        viewport.x = viewport.x.transformed(scale: 2, anchor: 0.5)
        #expect(viewport.x.visible(in: 0...400) == 100...300)
        #expect(viewport.y == full.y)
        viewport.x = viewport.x.transformed(scale: 1, anchor: 0.5, translation: 1)
        #expect(viewport.x.visible(in: 0...400) == 0...200)
        viewport.y = viewport.y.transformed(scale: 2, anchor: 0.75, translation: -0.5)
        #expect(viewport.y.visible(in: 40...80) == 60...80)
        #expect(viewport.x.visible(in: 0...400) == 0...200)
        #expect(viewport.x.transformed(scale: 0, anchor: 0.5) == viewport.x)
        #expect(viewport.x.transformed(scale: 0.1, anchor: 0.5) == full.x)
    }

    @Test func existingModelPreferencesDecodeAndSaveDistinctRanges() throws {
        let legacy = Data(#"{"roster":["model-a"],"watchlist":["model-b"],"defaultChartMode":"speedVsIntelligence"}"#.utf8)
        var prefs = try JSONDecoder().decode(ModelIntelligencePreferences.self, from: legacy)
        #expect(prefs.chartViewports.isEmpty)
        prefs.chartViewports["speedVsIntelligence"] = ChartViewport(x: ChartAxisRange(start: 0.1, span: 0.25))
        prefs.chartViewports["valueFrontier"] = ChartViewport(y: ChartAxisRange(start: 0.3, span: 0.5))
        let restored = try JSONDecoder().decode(ModelIntelligencePreferences.self, from: JSONEncoder().encode(prefs))
        #expect(restored == prefs)
        #expect(restored.roster == ["model-a"])
        #expect(restored.watchlist == ["model-b"])
        #expect(restored.defaultChartMode == .speedVsIntelligence)
    }
}
