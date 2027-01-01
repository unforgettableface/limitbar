#if DEBUG || ROOMIES_INTERNAL_TEST
import LimitBarKit
import SwiftUI

struct BenchmarkProviderSettings: View {
    @ObservedObject var modelStore: ModelIntelligenceStore
    @EnvironmentObject private var roomies: CompanionStore
    @State private var draft: Set<String>?
    var onConfirm: () -> Void = {}

    private var providers: [RosterHierarchyBuilder.ProviderNode] {
        guard let catalog = modelStore.catalog else { return [] }
        return RosterHierarchyBuilder.buildTree(
            catalog: catalog, activeReadings: roomies.trackedReadings, preferences: modelStore.preferences
        )
    }

    private var selected: Set<String> {
        draft ?? modelStore.preferences.publishedProviderIDs ?? []
    }

    var body: some View {
        List {
            if modelStore.catalog == nil {
                ContentUnavailableView("Catalog needed", systemImage: "chart.bar.doc.horizontal",
                                       description: Text("Connect Artificial Analysis from Model Intelligence to choose providers."))
            } else {
                Section {
                    ForEach(providers) { provider in
                        Toggle(isOn: included(provider.id)) {
                            providerLabel(provider)
                        }
                        .accessibilityIdentifier("benchmark-provider-\(provider.id)")
                    }
                    ForEach(selected.subtracting(providers.map(\.id)).sorted(), id: \.self) { id in
                        Toggle(id, isOn: included(id))
                    }
                } header: {
                    Text(modelStore.preferences.publishedProviderIDs == nil
                         ? "Which providers do you use?"
                         : "Benchmark providers")
                } footer: {
                    Text("Choose the providers you want in your regular comparisons. You can edit this list here anytime.")
                }

                if modelStore.preferences.publishedProviderIDs == nil {
                    Section {
                        Button("Next") {
                            var preferences = modelStore.preferences
                            preferences.publishedProviderIDs = selected
                            if let catalog = modelStore.catalog, preferences.publishedComparisonIDs == nil {
                                preferences.publishedComparisonIDs = PublishedBenchmarks.defaultComparison(
                                    from: PublishedBenchmarks.currentModels(in: catalog),
                                    providers: selected, preferences: preferences
                                )
                            }
                            modelStore.preferences = preferences
                            onConfirm()
                        }
                        .disabled(selected.isEmpty)
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("benchmark-confirm-providers")
                    }
                }
            }
        }
        .navigationTitle("Benchmark providers")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if modelStore.preferences.publishedProviderIDs == nil && draft == nil {
                let roster = modelStore.preferences.roster
                draft = Set(providers.filter { !$0.allModelIDs.isDisjoint(with: roster) }.map(\.id))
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

struct PublishedModelPicker: View {
    let providers: [RosterHierarchyBuilder.ProviderNode]
    let roster: Set<String>
    let editing: AAModel?
    let selectedIDs: Set<String>
    let guestID: String?
    var onSelect: (AAModel, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showingOthers = false
    @State private var expandedProvider: String?
    @State private var expandedFamily: String?
    @State private var showAllFamilies = false
    @State private var compareOnce = false
    @State private var picked: AAModel?
    @State private var locallySelected: Set<String> = []
    @State private var localGuest: String?

    private var personal: [RosterHierarchyBuilder.ProviderNode] { providers.filter { roster.contains($0.id) } }
    private var others: [RosterHierarchyBuilder.ProviderNode] { providers.filter { !roster.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List {
                if providers.isEmpty {
                    ContentUnavailableView("No recently measured models", systemImage: "chart.bar.doc.horizontal",
                                           description: Text("Refresh the catalog or browse the full catalog for published scores."))
                }
                if !personal.isEmpty {
                    Section("Your providers") {
                        ForEach(personal) { provider in providerRows(provider) }
                    }
                }
                if !others.isEmpty {
                    Section {
                        DisclosureGroup("Other providers · compare once", isExpanded: $showingOthers) {
                            ForEach(others) { provider in providerRows(provider) }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let picked, locallySelected.contains(picked.id) {
                    Label("\(picked.reasoningVariant.familyTitle) · \(effortLabel(picked)) · \(compareOnce || !roster.contains(RosterHierarchyBuilder.creatorKey(for: picked)) ? "This session" : "In comparison")",
                          systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(14)
                        .background(.regularMaterial)
                        .accessibilityIdentifier("benchmark-picked-model")
                }
            }
            .navigationTitle(editing == nil ? "Add a model" : "Change model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                        .accessibilityIdentifier("benchmark-close-picker")
                }
                if editing == nil && !personal.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Menu("Options", systemImage: "ellipsis.circle") {
                            Toggle("Compare once", isOn: $compareOnce)
                        }
                    }
                }
            }
            .onAppear {
                locallySelected = selectedIDs
                localGuest = guestID
                guard let editing else { return }
                let provider = RosterHierarchyBuilder.creatorKey(for: editing)
                expandedProvider = provider
                expandedFamily = editing.reasoningVariant.familyKey
                showingOthers = !roster.contains(provider)
            }
        }
    }

    @ViewBuilder
    private func providerRows(_ provider: RosterHierarchyBuilder.ProviderNode) -> some View {
        let expanded = expandedProvider == provider.id
        Button {
            expandedProvider = expanded ? nil : provider.id
            expandedFamily = nil
            showAllFamilies = false
        } label: {
            HStack {
                providerLabel(provider)
                Spacer()
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .frame(minHeight: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("benchmark-expand-provider-\(provider.id)")
        if expanded {
            let families = visibleFamilies(provider)
            ForEach(families.prefix(showAllFamilies ? families.count : 5)) { family in
                familyRow(family)
                    .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
            }
            if families.count > 5 && !showAllFamilies {
                Button("Show all \(families.count) models") { showAllFamilies = true }
                    .font(.subheadline)
            }
        }
    }

    private func visibleFamilies(_ provider: RosterHierarchyBuilder.ProviderNode) -> [RosterHierarchyBuilder.FamilyNode] {
        guard let editing,
              let selected = provider.families.first(where: { $0.id == editing.reasoningVariant.familyKey }) else {
            return provider.families
        }
        return [selected] + provider.families.filter { $0.id != selected.id }
    }

    private func familyRow(_ family: RosterHierarchyBuilder.FamilyNode) -> some View {
        let expanded = expandedFamily == family.id
        let variants = family.variants
        let selected = variants.first(where: { $0.id == picked?.id || $0.id == editing?.id && picked == nil })
        let chosenCount = variants.filter { locallySelected.contains($0.id) }.count
        let preferred = selected ?? variants.first(where: { locallySelected.contains($0.id) })
            ?? variants.first(where: { $0.reasoningVariant.effortRank == 2 }) ?? variants[0]
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                expandedFamily = family.id
                if editing != nil || variants.count == 1 { choose(preferred) }
                else { picked = preferred }
            } label: {
                HStack {
                    Text(family.title).fontWeight(.semibold)
                    Spacer(minLength: 8)
                    if chosenCount > 0 {
                        if chosenCount > 1 { Text("\(chosenCount)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                    } else {
                        Image(systemName: variants.count > 1 ? "slider.horizontal.3" : "plus.circle")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("benchmark-family-\(family.id)")
            if expanded && variants.count > 1 {
                let index = variants.firstIndex { $0.id == preferred.id } ?? 0
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("Reasoning effort")
                        Spacer()
                        Text(effortLabel(preferred)).fontWeight(.semibold)
                    }
                    .font(.subheadline)
                    Slider(value: Binding(
                        get: { Double(index) },
                        set: {
                            let variant = variants[Int($0.rounded())]
                            if editing != nil { choose(variant) } else { picked = variant }
                        }
                    ), in: 0...Double(variants.count - 1), step: 1)
                    .accessibilityLabel("Reasoning effort")
                    .accessibilityValue(effortLabel(preferred))
                    .accessibilityIdentifier("benchmark-effort-slider")
                    HStack(alignment: .top) {
                        if !typeSize.isAccessibilitySize && variants.count <= 5
                            && variants.allSatisfy({ effortLabel($0).count <= 10 }) {
                            ForEach(variants) { variant in
                                if variant.id != variants.first?.id { Spacer(minLength: 4) }
                                Text(effortLabel(variant))
                                    .fontWeight(variant.id == preferred.id ? .semibold : .regular)
                            }
                        } else {
                            Text(effortLabel(variants[0]))
                            Spacer()
                            Text(effortLabel(variants[variants.count - 1]))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                    if editing == nil {
                        Button(locallySelected.contains(preferred.id) ? "Already selected" : "Add \(effortLabel(preferred))", systemImage: "plus.circle") {
                            choose(preferred)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(locallySelected.contains(preferred.id))
                        .accessibilityIdentifier("benchmark-confirm-effort")
                    }
                }
                .padding(12)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(.leading, 18)
    }

    private func effortLabel(_ model: AAModel) -> String {
        let label = model.reasoningVariant.variantLabel ?? "Default"
        return label.lowercased() == "xhigh" ? "Extra high" : label
    }

    private func choose(_ model: AAModel) {
        let outside = !roster.contains(RosterHierarchyBuilder.creatorKey(for: model))
        let once = compareOnce || outside
        if editing != nil, let old = picked ?? editing { locallySelected.remove(old.id) }
        if once {
            if let localGuest { locallySelected.remove(localGuest) }
            localGuest = model.id
        } else if localGuest == model.id { localGuest = nil }
        picked = model
        locallySelected.insert(model.id)
        onSelect(model, once)
    }
}

/// Neutral fallback mark for AA providers without a Roomies brand logo: a monogram chip.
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
private func providerLabel(_ provider: RosterHierarchyBuilder.ProviderNode) -> some View {
    HStack(spacing: 10) {
        if let id = provider.roomiesProviderID {
            RoomVendorMark(id: id, size: 22).accessibilityHidden(true)
        } else {
            ProviderInitialMark(name: provider.displayName, size: 22)
        }
        Text(provider.displayName == provider.creatorName ? provider.creatorName : "\(provider.creatorName) · \(provider.displayName)")
    }
}
#endif
