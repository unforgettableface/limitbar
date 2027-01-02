import LimitBarKit
import SwiftUI

// MARK: - Benchmark Provider Selection (Provider-Neutral)

struct BenchmarkProviderSettings: View {
    @ObservedObject var modelStore: ModelIntelligenceStore
    @EnvironmentObject private var roomies: CompanionStore
    @State private var draft: Set<String>?
    var onConfirm: () -> Void = {}

    private var providers: [MultiSourceHierarchyBuilder.ProviderNode] {
        MultiSourceHierarchyBuilder.buildTree(
            snapshot: modelStore.multiSourceSnapshot,
            activeReadings: roomies.trackedReadings,
            selectedIDs: Set(modelStore.activeComparisonIDs),
            focusedMetricID: modelStore.activeBenchmarkMetricID
        )
    }

    private var selected: Set<String> {
        draft ?? modelStore.preferences.publishedProviderIDs ?? Set(providers.map(\.id))
    }

    var body: some View {
        List {
            Section {
                ForEach(providers) { provider in
                    Toggle(isOn: included(provider.id)) {
                        multiSourceProviderLabel(provider)
                    }
                    .accessibilityIdentifier("benchmark-provider-\(provider.id)")
                }
            } header: {
                Text(modelStore.preferences.publishedProviderIDs == nil
                     ? "Which providers do you use?"
                     : "Benchmark providers")
            } footer: {
                Text("Choose the providers shown by default in your rankings. You can still compare any model from other labs at any time.")
            }

            if modelStore.preferences.publishedProviderIDs == nil {
                Section {
                    Button("Save providers") {
                        modelStore.preferences.publishedProviderIDs = selected
                        onConfirm()
                    }
                    .disabled(selected.isEmpty)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("benchmark-confirm-providers")
                }
            }
        }
        .navigationTitle("Benchmark providers")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear {
            if modelStore.preferences.publishedProviderIDs == nil && draft == nil {
                let active = Set(providers.filter(\.isUsedInRoomies).map(\.id))
                draft = active.isEmpty ? Set(providers.prefix(4).map(\.id)) : active
            }
        }
    }

    private func included(_ id: String) -> Binding<Bool> {
        Binding {
            selected.contains(id)
        } set: { on in
            var next = selected
            if on { next.insert(id) } else { next.remove(id) }
            if modelStore.preferences.publishedProviderIDs == nil {
                draft = next
            } else {
                modelStore.preferences.publishedProviderIDs = next
            }
        }
    }
}

// MARK: - V36 Owner-Reviewed Model-First Multi-Select -> Reasoning Variant Picker

/// Implements the V36 owner-reviewed picker flow:
/// 1. Collapsed provider-only list first.
/// 2. Expand provider -> current consumer-available families first; explicit collapsible "Older & unverified" section.
/// 3. Expand family -> independent checkmarks for each reasoning effort (Low / Medium / High / Extra high / Max)
///    plus a clearly separated Persistent execution mode row ONLY where genuinely supported.
/// 4. Expanding another family or provider preserves every earlier selection (no silent displacement).
/// 5. Live selected-count strip at the bottom with zero redundant Done friction.
struct MultiSourceModelPicker: View {
    let snapshot: MultiSourceBenchmarkSnapshot
    let activeReadings: [ProviderReading]
    let focusedMetricID: String
    @Binding var selectedIDs: [String]
    var onInspect: (UnifiedModelRecord) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var expandedProviders: Set<String> = []
    @State private var expandedFamilies: Set<String> = []
    @State private var showOlderForProviders: Set<String> = []
    @State private var searchText = ""

    private var selectedSet: Set<String> { Set(selectedIDs) }

    private var providers: [MultiSourceHierarchyBuilder.ProviderNode] {
        let tree = MultiSourceHierarchyBuilder.buildTree(
            snapshot: snapshot,
            activeReadings: activeReadings,
            selectedIDs: selectedSet,
            focusedMetricID: focusedMetricID
        )
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return tree }
        return tree.compactMap { provider in
            if provider.displayName.localizedCaseInsensitiveContains(q)
                || provider.creatorName.localizedCaseInsensitiveContains(q) {
                return provider
            }
            let cur = provider.currentFamilies.filter { fam in
                fam.title.localizedCaseInsensitiveContains(q)
                    || fam.variants.contains { $0.identity.displayTitle.localizedCaseInsensitiveContains(q) }
            }
            let old = provider.olderOrUnknownFamilies.filter { fam in
                fam.title.localizedCaseInsensitiveContains(q)
                    || fam.variants.contains { $0.identity.displayTitle.localizedCaseInsensitiveContains(q) }
            }
            guard !cur.isEmpty || !old.isEmpty else { return nil }
            return MultiSourceHierarchyBuilder.ProviderNode(
                id: provider.id,
                displayName: provider.displayName,
                creatorName: provider.creatorName,
                roomiesProviderID: provider.roomiesProviderID,
                isUsedInRoomies: provider.isUsedInRoomies,
                currentFamilies: cur,
                olderOrUnknownFamilies: old
            )
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if providers.isEmpty {
                    ContentUnavailableView(
                        "No matching models",
                        systemImage: "magnifyingglass",
                        description: Text("Try a different provider or model family name.")
                    )
                } else {
                    Section {
                        ForEach(providers) { provider in
                            providerRow(provider)
                        }
                    } header: {
                        Text("Providers")
                    } footer: {
                        Text("Select a provider, then check any combination of models and reasoning efforts. Selections stay intact as you explore other families.")
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Filter providers or models")
            .safeAreaInset(edge: .bottom, spacing: 0) {
                selectionStrip
            }
            .navigationTitle("Select models")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("benchmark-close-picker")
                }
                if !selectedIDs.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Clear") { selectedIDs = [] }
                            .accessibilityIdentifier("picker-clear-all")
                    }
                }
            }
        }
    }

    private var selectionStrip: some View {
        HStack(spacing: 10) {
            Image(systemName: selectedIDs.isEmpty ? "circle" : "checkmark.circle.fill")
                .foregroundStyle(selectedIDs.isEmpty ? Color.secondary : Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(selectedIDs.isEmpty ? "No models selected" : "\(selectedIDs.count) selected for comparison")
                    .font(.subheadline.weight(.semibold))
                if !selectedIDs.isEmpty {
                    let previewNames = selectedIDs.prefix(3).compactMap { snapshot.model(id: $0)?.identity.displayTitle }
                    let suffix = selectedIDs.count > 3 ? " +\(selectedIDs.count - 3) more" : ""
                    Text(previewNames.joined(separator: " · ") + suffix)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Button("Compare") { dismiss() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(selectedIDs.isEmpty)
                .accessibilityIdentifier("picker-apply-selection")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
        .accessibilityIdentifier("benchmark-selection-strip")
    }

    @ViewBuilder
    private func providerRow(_ provider: MultiSourceHierarchyBuilder.ProviderNode) -> some View {
        let isExpanded = expandedProviders.contains(provider.id) || !searchText.isEmpty
        let count = provider.selectedCount(in: selectedSet)

        Button {
            withAnimation(.snappy(duration: 0.22)) {
                if expandedProviders.contains(provider.id) {
                    expandedProviders.remove(provider.id)
                } else {
                    expandedProviders.insert(provider.id)
                }
            }
        } label: {
            HStack(spacing: 10) {
                multiSourceProviderLabel(provider)
                Spacer(minLength: 6)
                if count > 0 {
                    Text("\(count)")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                }
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("benchmark-expand-provider-\(provider.id)")

        if isExpanded {
            ForEach(provider.currentFamilies) { family in
                familyRow(family)
            }
            if !provider.olderOrUnknownFamilies.isEmpty {
                let showOlder = showOlderForProviders.contains(provider.id) || !searchText.isEmpty
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        if showOlderForProviders.contains(provider.id) {
                            showOlderForProviders.remove(provider.id)
                        } else {
                            showOlderForProviders.insert(provider.id)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showOlder ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.semibold))
                        Text("Older & unverified availability (\(provider.olderOrUnknownFamilies.count))")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.leading, 14)
                    .frame(minHeight: 30, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("benchmark-older-\(provider.id)")

                if showOlder {
                    ForEach(provider.olderOrUnknownFamilies) { family in
                        familyRow(family)
                    }
                }
            }
        }
    }

    private func familyRow(_ family: MultiSourceHierarchyBuilder.FamilyNode) -> some View {
        let isExpanded = expandedFamilies.contains(family.id)
        let chosenCount = family.selectedCount(in: selectedSet)
        let singleVariant = family.variants.count == 1 ? family.variants.first : nil

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    if let single = singleVariant {
                        toggleID(single.id)
                    } else {
                        withAnimation(.snappy(duration: 0.2)) {
                            if expandedFamilies.contains(family.id) {
                                expandedFamilies.remove(family.id)
                            } else {
                                expandedFamilies.insert(family.id)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: chosenCount > 0 ? "checkmark.circle.fill" : (singleVariant == nil ? "list.bullet.circle" : "circle"))
                            .foregroundStyle(chosenCount > 0 ? Color.accentColor : Color.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(family.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                if family.availability != .currentConsumer {
                                    Text(family.availability.title)
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.secondary.opacity(0.14)))
                                }
                            }
                            Text(familySubtitle(family))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        if chosenCount > 0 && singleVariant == nil {
                            Text("\(chosenCount) checked")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                        if singleVariant == nil {
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("benchmark-family-\(family.id)")
            }

            if isExpanded && family.variants.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    if !family.linearEffortVariants.isEmpty {
                        Text("Reasoning effort")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(family.linearEffortVariants) { variant in
                            variantCheckRow(variant)
                        }
                    }
                    if !family.persistentVariants.isEmpty {
                        Divider().padding(.vertical, 2)
                        Text("Execution mode (separate from effort)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(family.persistentVariants) { variant in
                            variantCheckRow(variant)
                        }
                    }
                }
                .padding(10)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(.leading, 14)
    }

    private func variantCheckRow(_ variant: UnifiedModelRecord) -> some View {
        let on = selectedSet.contains(variant.id)
        let metric = snapshot.metrics[focusedMetricID]
        let valueText = metric.map { $0.unit.format(variant.value(for: $0.id)) } ?? "—"
        return HStack(spacing: 8) {
            Button {
                toggleID(variant.id)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: on ? "checkmark.square.fill" : "square")
                        .font(.body)
                        .foregroundStyle(on ? Color.accentColor : Color.secondary)
                    Text(variant.identity.shortEffortLabel)
                        .font(.subheadline.weight(on ? .semibold : .regular))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 4)
                    Text(valueText)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(variant.value(for: focusedMetricID) == nil ? .secondary : .primary)
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("picker-variant-\(variant.id)")
            .accessibilityAddTraits(on ? .isSelected : [])

            Button {
                onInspect(variant)
            } label: {
                Image(systemName: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Model card for \(variant.identity.displayTitle)")
        }
    }

    private func familySubtitle(_ family: MultiSourceHierarchyBuilder.FamilyNode) -> String {
        var parts: [String] = []
        if let metric = snapshot.metrics[focusedMetricID], let top = family.topScore {
            parts.append("\(metric.shortName) \(metric.unit.format(top))")
        }
        if family.variants.count > 1 {
            let labels = family.variants.map(\.identity.shortEffortLabel)
            parts.append(labels.joined(separator: " · "))
        } else if let only = family.variants.first, only.identity.reasoningEffort != nil || only.identity.executionMode == .persistent {
            parts.append(only.identity.shortEffortLabel)
        }
        return parts.isEmpty ? "Tap to inspect variants" : parts.joined(separator: "  ·  ")
    }

    private func toggleID(_ id: String) {
        if let idx = selectedIDs.firstIndex(of: id) {
            selectedIDs.remove(at: idx)
        } else {
            selectedIDs.append(id)
        }
    }
}

/// Neutral fallback mark for providers without a Roomies brand logo: a monogram chip.
struct ProviderInitialMark: View {
    let name: String
    var size: CGFloat = 22

    private var letter: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1).uppercased()
    }

    var body: some View {
        Text(letter.isEmpty ? "?" : letter)
            .font(.system(size: size * 0.48, weight: .bold))
            .foregroundStyle(.secondary)
            .frame(width: size, height: size)
            .background(Circle().fill(Color.secondary.opacity(0.14)))
            .accessibilityHidden(true)
    }
}

@MainActor
func multiSourceProviderLabel(_ provider: MultiSourceHierarchyBuilder.ProviderNode) -> some View {
    HStack(spacing: 10) {
        if let id = provider.roomiesProviderID {
            RoomVendorMark(id: id, size: 22).accessibilityHidden(true)
        } else {
            ProviderInitialMark(name: provider.displayName, size: 22)
        }
        VStack(alignment: .leading, spacing: 1) {
            Text(provider.displayName == provider.creatorName
                 ? provider.creatorName
                 : "\(provider.creatorName) · \(provider.displayName)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            if provider.isUsedInRoomies {
                Text("Active in Roomies")
                    .font(.caption2)
                    .foregroundStyle(.green)
            }
        }
    }
}
