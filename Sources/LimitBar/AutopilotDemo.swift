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
    @State private var queueMode = true
    @State private var jobs: [QuotaTask] = [.coding, .overnight, .research, .tiny]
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
                Picker("View", selection: $queueMode) {
                    Text("What-if queue").tag(true)
                    Text("Single job").tag(false)
                }.pickerStyle(.segmented)
                if queueMode {
                    workload
                } else {
                    AutopilotCard(plan: fixture.make(now: now).plan(task), task: $task, expanded: $expanded) { _ in
                        Image(systemName: "circle.hexagongrid.fill").accessibilityHidden(true)
                    }
                }
            }.padding(20)
        }
        .frame(minWidth: 360, minHeight: 440)
    }

    private var workload: some View {
        let scenario = fixture.make(now: now)
        let decisions = QuotaWorkload.plan(jobs, readings: scenario.snapshot.readings,
                                           history: scenario.history, now: now)
        return VStack(alignment: .leading, spacing: 10) {
            Text("What-if queue").font(.headline)
            Text("First row gets first dibs. Holds use percentage points, not measured job costs. Refills and banked resets are not credited.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Menu("Add job") {
                    ForEach(QuotaTask.allCases, id: \.self) { kind in
                        Button(kind.title) { jobs.append(kind) }
                    }
                }.disabled(jobs.count >= QuotaWorkload.maxJobs)
                Spacer()
                Text("\(decisions.filter { $0.route != nil }.count) fit · \(decisions.filter { $0.route == nil }.count) deferred")
                    .font(.caption.monospacedDigit())
            }
            if decisions.isEmpty {
                Text("Add a job to try a batch.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(decisions) { item in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(item.id + 1). \(item.task.title) · \(item.route?.title ?? "Deferred")")
                            .font(.subheadline.weight(.semibold))
                        Text(item.reason).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { jobs.swapAt(item.id - 1, item.id) } label: { Image(systemName: "arrow.up") }
                        .disabled(item.id == 0).accessibilityLabel("Move \(item.task.title) earlier")
                    Button { jobs.remove(at: item.id) } label: { Image(systemName: "minus.circle") }
                        .accessibilityLabel("Remove \(item.task.title)")
                }
                .buttonStyle(.borderless)
                .padding(8)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    @MainActor static func render(_ fixture: AutopilotFixture, path: String) -> Bool {
        _ = NSApplication.shared
        let view = Self(fixture: fixture).frame(width: 520, height: 620)
            .background(Color(nsColor: .windowBackgroundColor))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            return false
        }
        do {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            return true
        } catch { return false }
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
