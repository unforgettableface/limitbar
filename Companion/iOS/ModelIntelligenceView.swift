import LimitBarKit
import SwiftUI

/// Unified Models workspace across iPhone, iPad Command Deck, and iPhone Duo.
/// Powered by the independent, licensed multi-source benchmark registry (LiveBench 2.0, Arena, Epoch AI internal, OpenRouter metadata).
/// Keeps Artificial Analysis out of public mode and avoids displaying unshipped Council UI.
struct ModelIntelligenceView: View {
    enum LayoutMode { case compact, splitWide }

    var layoutMode: LayoutMode = .compact
    var externalSelectedModelID: Binding<String?>? = nil
    var usesPublishedDashboard = true

    @StateObject private var modelStore = ModelIntelligenceStore.shared
    @EnvironmentObject private var roomies: CompanionStore

    @State private var internalSelectedID: String?
    @State private var inspectedModel: UnifiedModelRecord?
    @State private var showSettings = false

    private var selectedModelIDBinding: Binding<String?> {
        externalSelectedModelID ?? $internalSelectedID
    }

    private var snapshot: MultiSourceBenchmarkSnapshot {
        modelStore.multiSourceSnapshot
    }

    private var activeInspectedModel: UnifiedModelRecord? {
        if let id = selectedModelIDBinding.wrappedValue, let hit = snapshot.model(id: id) {
            return hit
        }
        if let first = modelStore.activeComparisonIDs.first, let hit = snapshot.model(id: first) {
            return hit
        }
        return snapshot.models.first
    }

    var body: some View {
        GeometryReader { geo in
            let inlineInspector = (layoutMode == .splitWide && geo.size.width >= 760)
            if inlineInspector {
                HStack(alignment: .top, spacing: 14) {
                    mainColumn(inlineInspector: true)
                        .frame(maxWidth: .infinity)
                    if let active = activeInspectedModel {
                        MultiSourceModelCardSheet(
                            model: active,
                            modelStore: modelStore,
                            showsDismiss: false
                        )
                        .environmentObject(roomies)
                        .frame(width: 340)
                        .padding(.top, 8)
                    }
                }
                .padding(.horizontal, 14)
            } else {
                mainColumn(inlineInspector: false)
            }
        }
        .sheet(item: $inspectedModel) { model in
            MultiSourceModelCardSheet(
                model: model,
                modelStore: modelStore,
                showsDismiss: true,
                onDismiss: { inspectedModel = nil }
            )
            .environmentObject(roomies)
        }
        .sheet(isPresented: $showSettings) {
            ModelSettingsSheet(modelStore: modelStore)
                .environmentObject(roomies)
        }
    }

    private func mainColumn(inlineInspector: Bool) -> some View {
        VStack(spacing: 10) {
            headerBar(inlineInspector: inlineInspector)

            if let issue = modelStore.issue {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(issue).lineLimit(2)
                    Spacer()
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .phoneGlassCard(cornerRadius: 12)
                .padding(.horizontal, inlineInspector ? 0 : 12)
            }

            ScrollView {
                PublishedBenchmarksView(
                    modelStore: modelStore,
                    onInspect: { model in
                        selectedModelIDBinding.wrappedValue = model.id
                        if !inlineInspector && externalSelectedModelID == nil {
                            inspectedModel = model
                        }
                    },
                    onOpenSettings: { showSettings = true }
                )
                .padding(.horizontal, inlineInspector ? 0 : 14)
                .padding(.bottom, 64)
            }
        }
        .padding(.top, 8)
    }

    private func headerBar(inlineInspector: Bool) -> some View {
        let activeSrc = modelStore.activeBenchmarkSourceID
        let release = snapshot.sourceReleases[activeSrc]
        let isStale = snapshot.freshness(for: activeSrc) == .stale
        let isRefreshing = !modelStore.refreshingSources.isEmpty

        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Models")
                    .font(.title3.weight(.bold))
                HStack(spacing: 5) {
                    if let release {
                        Text("\(release.license.sourceName.replacingOccurrences(of: " Leaderboard Dataset", with: "").replacingOccurrences(of: " · Capabilities & benchmarking", with: "")) · \(release.releaseVersion)")
                            .foregroundStyle(.secondary)
                        if isStale {
                            Text("· Stale")
                                .foregroundStyle(.orange)
                        }
                    } else {
                        Text("Multi-source benchmarks")
                            .foregroundStyle(.secondary)
                    }
                    if snapshot.isFixtureSnapshot {
                        Text("Snapshot")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.14)))
                    }
                }
                .font(.caption2)
                .lineLimit(1)
            }
            Spacer()

            if isRefreshing {
                ProgressView()
                    .frame(width: 34, height: 34)
            } else {
                Button {
                    Task { await modelStore.refreshMultiSource() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.bordered)
                .clipShape(Circle())
                .accessibilityLabel("Refresh benchmark sources")
                .accessibilityIdentifier("benchmark-refresh-all")
            }

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.bordered)
            .clipShape(Circle())
            .accessibilityLabel("Model Settings")
            .accessibilityIdentifier("benchmark-options")
        }
        .padding(.horizontal, inlineInspector ? 0 : 14)
    }
}
