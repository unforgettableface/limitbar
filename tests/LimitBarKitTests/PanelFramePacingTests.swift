import Foundation
import Testing
import LimitBarKit

@Suite("Panel animation & closed-panel idle policy")
struct PanelFramePacingTests {
    @Test func closedPanelRunsZeroTimersAndHidesRim() {
        #expect(!PanelAnimationPolicy.runsPeriodicCountdown(panelVisible: false))
        #expect(PanelAnimationPolicy.runsPeriodicCountdown(panelVisible: true))

        // Closed panel ALWAYS hides rim even if user opted into Rainbow edge.
        #expect(PanelAnimationPolicy.edgeRimMode(panelVisible: false, edgeGlow: true, reduceMotion: false) == .hidden)
        #expect(PanelAnimationPolicy.edgeRimMode(panelVisible: false, edgeGlow: true, reduceMotion: true) == .hidden)
        #expect(PanelAnimationPolicy.edgeRimMode(panelVisible: false, edgeGlow: false, reduceMotion: false) == .hidden)
    }

    @Test func openPanelHonorsOptInAndReduceMotion() {
        #expect(PanelAnimationPolicy.edgeRimMode(panelVisible: true, edgeGlow: false, reduceMotion: false) == .hidden)
        #expect(PanelAnimationPolicy.edgeRimMode(panelVisible: true, edgeGlow: true, reduceMotion: true) == .staticRim)
        #expect(PanelAnimationPolicy.edgeRimMode(panelVisible: true, edgeGlow: true, reduceMotion: false) == .animatedProMotion)
    }

    @Test func proMotionAngleAdvancesSmoothlyAt120Hz() {
        let start = Date(timeIntervalSinceReferenceDate: 1000.0)
        let step: TimeInterval = 1.0 / 120.0
        var prev = PanelAnimationPolicy.rimAngle(at: start)
        for frame in 1...120 {
            let cur = PanelAnimationPolicy.rimAngle(at: start.addingTimeInterval(Double(frame) * step))
            let delta = (cur - prev + 360).truncatingRemainder(dividingBy: 360)
            #expect(abs(delta - (PanelAnimationPolicy.rimDegreesPerSecond / 120.0)) < 0.001)
            prev = cur
        }
        // Full 1-second rotation equals rimDegreesPerSecond (22°/s).
        let end = PanelAnimationPolicy.rimAngle(at: start.addingTimeInterval(1.0))
        let total = (end - PanelAnimationPolicy.rimAngle(at: start) + 360).truncatingRemainder(dividingBy: 360)
        #expect(abs(total - PanelAnimationPolicy.rimDegreesPerSecond) < 0.001)
    }
}
