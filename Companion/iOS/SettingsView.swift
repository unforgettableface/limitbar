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
    @State private var showManage = false
    @State private var restoring = false
    @State private var restoreMessage: String?
    @State private var copiedReceipt = false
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
                Section("Your Mac") { SyncStatusHeader() }

                Section {
                    if pro.isPro {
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
                            .accessibilityValue(on ? "Tracked" : "Not tracked")
                            if on {
                                Toggle("Gives resets?", isOn: Binding(
                                    get: { appearance.givesResets(r.id) },
                                    set: { appearance.setGivesResets(r.id, $0) }
                                ))
                                .toggleStyle(PhoneCircularCheckboxStyle(size: 16))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.leading, 28)
                            }
                        }
                    }
                } header: {
                    Text("Tracked providers")
                } footer: {
                    if let limit = store.tier.providerLimit {
                        Text("The free version tracks up to \(limit) providers on this iPhone and its widgets. Roomies Pro removes the limit.")
                    } else {
                        Text("Pro: every provider can be tracked.")
                    }
                }

                Section {
                    Button { showBanked = true } label: {
                        LabeledContent("Banked resets", value: "\(upcomingResets) upcoming")
                    }
                    .accessibilityIdentifier("settings-banked-resets")
                } header: { Text("Banked resets") } footer: {
                    Text("Codex resets come from your Mac on their own. Other providers don't share theirs, so add those here and the app counts down to them. Passed resets move to Expired and are deleted after a week.")
                }

                Section("Liquid Glass & Home Screen Overlay") {
                    HomeScreenOverlayControls()
                        .padding(.vertical, 4)
                }

                Section("Sync") {
                    let receipt = store.diagnosticReceipt
                    LabeledContent("Last successful sync",
                                   value: store.snapshot.lastSyncSuccess.map { QuotaFormat.age($0, now: store.now) } ?? "never")
                    LabeledContent("Cloud environment", value: receipt.cloudEnvironment.rawValue)
                    LabeledContent("Diagnosis", value: receipt.headline)
                    if receipt.verdict != .healthy {
                        Text(receipt.detail).font(.footnote).foregroundStyle(.secondary)
                    }
                    if let e = store.snapshot.lastSyncError { Text(e).font(.footnote).foregroundStyle(.secondary) }
                    ForEach(store.snapshot.sources, id: \.id) { s in
                        LabeledContent(s.name, value: s.appVersion.map { "Roomies \($0)" } ?? "")
                    }
                    Button("Sync now") { Task { await store.sync() } }
                    Button(copiedReceipt ? "Diagnostic receipt copied" : "Copy diagnostic receipt") {
                        UIPasteboard.general.string = receipt.redactedJSON()
                        copiedReceipt = true
                    }
                    .accessibilityIdentifier("settings-copy-diagnostic-receipt")
                }

                Section {
                    Toggle("Show sample data", isOn: Binding(get: { store.settings.showSampleData },
                                                             set: { store.setShowSampleData($0) }))
                } footer: {
                    Text("Demo numbers, always labelled \"Sample data\". They are replaced as soon as a Mac syncs.")
                }

                #if DEBUG
                Section("Development") {
                    Picker("Tier", selection: Binding(get: { store.settings.debugTier ?? .free },
                                                      set: { store.setDebugTier($0) })) {
                        Text("Free").tag(CompanionTier.free)
                        Text("Pro").tag(CompanionTier.pro)
                    }
                    Button("Forget synced data", role: .destructive) { store.resetLocalData() }
                }
                #endif

                Section("About") {
                    if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                        LabeledContent("Roomies", value: "V\(build)")
                    }
                    NavigationLink("Acknowledgements") { AcknowledgementsView() }
                }

                Section {
                    Text("Your Mac reads the limits; this iPhone only shows what your Mac publishes to your private iCloud. Nothing here contacts an AI provider, and no account credentials leave the Mac.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $showBanked) { BankedResetsView(resets: resetsBinding, reported: store.reportedResets, now: .now) }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .manageSubscriptionsSheet(isPresented: $showManage)
            .alert("Free limit reached", isPresented: $limitAlert) {
                Button("Get More Roomies") { showPaywall = true }
                Button("OK", role: .cancel) {}
            } message: {
                Text("Untrack a provider first, or tap Get More Roomies to track them all.")
            }
        }
    }
}
