#if DEBUG
import AppKit
import LimitBarKit
import RoomiesUI
import SwiftUI

/// An interactive fixture window, independent of menu-bar process, collector, and billing.
struct AutopilotDemo: View {
    @State private var fixture: AutopilotFixture
    @State private var task: QuotaTask = .coding
    @State private var expanded = false
    private let now = Date()

    init(fixture: AutopilotFixture) {
        _fixture = State(initialValue: fixture)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Roomies Quota Autopilot").font(.title2.bold())
                Text("Synthetic demo · recommendations only. No accounts or live usage.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker("Scenario", selection: $fixture) {
                    Text("Unused capacity").tag(AutopilotFixture.surplus)
                    Text("Weekly bottleneck").tag(AutopilotFixture.pressure)
                    Text("Unavailable").tag(AutopilotFixture.offline)
                    Text("Cold start").tag(AutopilotFixture.cold)
                }.pickerStyle(.menu)
                AutopilotCard(plan: fixture.make(now: now).plan(task), task: $task, expanded: $expanded) { _ in
                    Image(systemName: "circle.hexagongrid.fill").accessibilityHidden(true)
                }
            }.padding(20)
        }
        .frame(minWidth: 360, minHeight: 440)
    }

    @MainActor static func show(_ fixture: AutopilotFixture) {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 630),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = "Roomies · Quota Autopilot Demo"
        window.contentView = NSHostingView(rootView: Self(fixture: fixture))
        window.isReleasedWhenClosed = false
        let close = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { NSApplication.shared.stop(nil) }
        }
        defer { NotificationCenter.default.removeObserver(close) }
        window.center()
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        app.run()
    }
}
#endif
