import LimitBarKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: CompanionStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var appearance = PhoneAppearanceStore.shared
    @State private var limitAlert = false
    @AppStorage("dashboard.bankedResets.v1") private var resetsData = Data()
    @State private var showBanked = false
    @ObservedObject private var pro = ProStore.shared
    @State private var showPaywall = false
    #if DEBUG || ROOMIES_INTERNAL_TEST
    @State private var customizeBenchmarks = false
    @State private var showAAKey = false
    #endif
    @State private var showManage = false
    @State private var restoring = false
    @State private var restoreMessage: String?
    private var resetsBinding: Binding<[BankedReset]> {
        Binding(get: { (try? JSONDecoder().decode([BankedReset].self, from: resetsData)) ?? [] },
                set: { if let d = try? JSONEncoder().encode($0) { resetsData = d; BankedResetUpkeep.run(store.snapshot.readings) } })
    }
    private var upcomingResets: Int {
        BankedReset.active(BankedResetUpkeep.all(manual: resetsBinding.wrappedValue, readings: store.snapshot.readings), at: .now).count
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { showBanked = true } label: {
                        LabeledContent("Banked resets", value: "\(upcomingResets) upcoming")
                    }
                    .accessibilityIdentifier("settings-banked-resets")
                    NavigationLink {
                        trackedProviders
                    } label: {
                        LabeledContent("Tracked providers", value: "\(store.trackedReadings.count)")
                    }
                    .accessibilityIdentifier("settings-providers")
                    NavigationLink("Appearance") {
                        Form { HomeScreenOverlayControls().padding(.vertical, 4) }
                            .navigationTitle("Appearance")
                    }
                }

                #if DEBUG || ROOMIES_INTERNAL_TEST
                if UIDevice.current.userInterfaceIdiom == .phone {
                    Section("Artificial Analysis") {
                        NavigationLink("Benchmark providers") {
                            BenchmarkProviderSettings(modelStore: .shared)
                        }
                        .accessibilityIdentifier("settings-benchmark-providers")
                        Button("Customize Benchmarks") { customizeBenchmarks = true }
                        Button("API key") { showAAKey = true }
                            .accessibilityIdentifier("settings-aa-api-key")
                    }
                }
                #endif

                Section("Sync") {
                    NavigationLink {
                        SyncDetailsView()
                    } label: {
                        let age = store.snapshot.lastSyncSuccess.map { QuotaFormat.age($0, now: store.now) } ?? "Never"
                        let receipt = store.diagnosticReceipt
                        let clean = receipt.verdict == .healthy && store.snapshot.lastSyncError == nil
                        let health = receipt.verdict == .healthy && !clean ? "Sync issue" : receipt.headline
                        LabeledContent {
                            HStack(spacing: 6) {
                                Circle().fill(clean ? Color.green : Color.orange)
                                    .frame(width: 8, height: 8)
                                Text(age)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Last successful sync")
                                if !clean { Text(health).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Last successful sync")
                        .accessibilityValue("\(age), \(health)")
                    }
                    .accessibilityIdentifier("settings-sync-status")
                    Button(store.syncing ? "Syncing…" : "Sync now") { Task { await store.sync() } }
                        .disabled(store.syncing)
                }

                Section {
                    NavigationLink {
                        subscription
                    } label: {
                        if LocalEntitlements.isInternalTestBuild {
                            LabeledContent("Roomies Pro", value: "Developer testing")
                        } else if pro.isPro {
                            LabeledContent("Roomies Pro", value: pro.activeProductName ?? "Active")
                        } else {
                            Text("Roomies Pro")
                        }
                    }
                }

                Section("About") {
                    if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                        LabeledContent("Roomies", value: "V\(build)")
                    }
                    #if DEBUG
                    NavigationLink("Development") {
                        Form {
                            Picker("Tier", selection: Binding(get: { store.settings.debugTier ?? .free },
                                                              set: { store.setDebugTier($0) })) {
                                Text("Free").tag(CompanionTier.free)
                                Text("Pro").tag(CompanionTier.pro)
                            }
                            Button("Forget synced data", role: .destructive) { store.resetLocalData() }
                        }.navigationTitle("Development")
                    }
                    #endif
                    NavigationLink("Acknowledgements") { AcknowledgementsView() }
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $showBanked) { BankedResetsView(resets: resetsBinding, reported: store.reportedResets, now: .now) }
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        #if DEBUG || ROOMIES_INTERNAL_TEST
        .sheet(isPresented: $customizeBenchmarks) { PersonalizeBenchmarksSheet(modelStore: .shared) }
        .sheet(isPresented: $showAAKey) { AAAPIKeySheet(modelStore: .shared) }
        #endif
    }

    private var subscription: some View {
        Form {
            Section {
                if LocalEntitlements.isInternalTestBuild {
                    LabeledContent("Roomies Pro", value: "Developer testing")
                    Text("All providers are available in this internal test build. StoreKit purchases remain separate.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if pro.isPro {
                    LabeledContent("Roomies Pro", value: pro.activeProductName ?? "Active")
                    Button("Manage subscription") { showManage = true }
                } else {
                    Button { showPaywall = true } label: {
                        Label("Get More Roomies", systemImage: "sparkles")
                    }
                    .accessibilityIdentifier("settings-get-pro")
                }
                Button(restoring ? "Restoring…" : "Restore purchases") {
                    restoring = true
                    Task {
                        restoreMessage = await pro.restore()
                        restoring = false
                    }
                }
                .disabled(restoring)
                if let m = restoreMessage { Text(m).font(.footnote).foregroundStyle(.secondary) }
            } header: {
                Text("Roomies Pro")
            } footer: {
                Text("Pro tracks every provider on this iPhone and in its widgets. The Mac app stays free. Subscriptions renew automatically until cancelled in your Apple Account settings.")
            }
        }
        .navigationTitle("Subscription")
        .manageSubscriptionsSheet(isPresented: $showManage)
    }

    private var trackedProviders: some View {
        Form {
            Section {
                ForEach(store.readings) { r in
                    let on = store.tracked.contains(r.id)
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            if store.toggleTracked(r.id) == .limitReached { limitAlert = true }
                        } label: {
                            HStack(spacing: 10) {
                                PhoneVendorMark(id: r.id, size: 18)
                                Text(r.quota.name).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(on ? Color.accentColor : .secondary)
                            }
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("settings-provider-" + r.id.rawValue)
                        .accessibilityValue(on ? "Tracked" : "Not tracked")
                        if on {
                            Toggle("Gives resets?", isOn: Binding(
                                get: { appearance.givesResets(r.id) },
                                set: { appearance.setGivesResets(r.id, $0) }
                            ))
                            .toggleStyle(PhoneCircularCheckboxStyle(size: 16))
                            .accessibilityLabel("\(r.quota.name) gives resets")
                            .accessibilityIdentifier("settings-resets-" + r.id.rawValue)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 28)
                        }
                    }
                }
            } footer: {
                if let limit = store.tier.providerLimit {
                    Text("The free plan tracks up to \(limit) providers.")
                }
            }

            if !store.availableCatalogProviders.isEmpty {
                Section {
                    ForEach(store.availableCatalogProviders) { entry in
                        let pending = store.pendingProviderActions[entry.id]
                        HStack(spacing: 10) {
                            PhoneVendorMark(id: entry.id, size: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                Text(pending == .enable ? "Requested on Mac…" : entry.setupHint)
                                    .font(.caption2)
                                    .foregroundStyle(pending == .enable ? .orange : .secondary)
                            }
                            Spacer()
                            Button(pending == .enable ? "Queued" : "Enable") {
                                Task { await store.requestProviderAction(entry.id, action: .enable) }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            .disabled(pending == .enable)
                            .accessibilityIdentifier("settings-enable-" + entry.id.rawValue)
                        }
                    }
                } header: {
                    Text("Enable on Mac")
                } footer: {
                    Text("Queues a non-secret enable request to your Mac over iCloud.")
                }
            }
        }
        .navigationTitle("Tracked providers")
        .alert("Free limit reached", isPresented: $limitAlert) {
            Button("Get More Roomies") { showPaywall = true }
            Button("OK", role: .cancel) {}
        } message: {
            Text("Untrack a provider first, or tap Get More Roomies to track them all.")
        }
    }
}

private struct SyncDetailsView: View {
    @EnvironmentObject private var store: CompanionStore
    @State private var copiedReceipt = false

    var body: some View {
        let receipt = store.diagnosticReceipt
        Form {
            Section {
                if let error = store.snapshot.lastSyncError, receipt.verdict == .healthy {
                    Text(error)
                } else {
                    Text(receipt.detail)
                    if let error = store.snapshot.lastSyncError, error != receipt.detail {
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Cloud environment", value: receipt.cloudEnvironment.rawValue)
            }
            if !store.snapshot.sources.isEmpty {
                Section("Sources") {
                    ForEach(store.snapshot.envelopes, id: \.envelope.source.id) { item in
                        LabeledContent {
                            Text(QuotaFormat.age(item.envelope.generatedAt, now: store.now))
                        } label: {
                            VStack(alignment: .leading) {
                                Text(item.envelope.source.name)
                                if let version = item.envelope.source.appVersion {
                                    Text("Roomies \(version)").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            Section {
                Button(copiedReceipt ? "Diagnostic receipt copied" : "Copy diagnostic receipt") {
                    UIPasteboard.general.string = receipt.redactedJSON()
                    copiedReceipt = true
                }
                .accessibilityIdentifier("settings-copy-diagnostic-receipt")
            }
        }
        .navigationTitle("Sync details")
    }
}
