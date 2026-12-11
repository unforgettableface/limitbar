import LimitBarKit
import StoreKit
import SwiftUI

/// Roomies Pro paywall. Apple's SubscriptionStoreView draws the plans, prices, trial terms, renewal wording and the
/// Subscribe button the way App Review expects; we add the pitch, Restore, and the Terms / Privacy links.
struct PaywallView: View {
    @ObservedObject private var pro = ProStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var message: String?

    var body: some View {
        NavigationStack {
            SubscriptionStoreView(productIDs: ProConfig.productIDs) {
                VStack(spacing: 10) {
                    Image(systemName: "rectangle.stack.badge.plus")
                        .font(.system(size: 44)).foregroundStyle(.tint)
                    Text("Roomies Pro").font(.largeTitle.bold())
                    Text("Track every provider your Mac reads, on this iPhone and in its widgets. Free tracks \(ProviderSelection.freeLimit).")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                .padding()
            }
            .subscriptionStoreButtonLabel(.multiline)
            .storeButton(.visible, for: .restorePurchases)
            .storeButton(.visible, for: .policies)
            .subscriptionStorePolicyDestination(url: ProConfig.termsOfUse, for: .termsOfService)
            .modifier(PrivacyPolicyLink())
            .onInAppPurchaseCompletion { _, result in
                await pro.refreshEntitlement()
                if case .success(.success) = result, pro.isPro { dismiss() }
            }
            .task { await pro.refreshEntitlement() }
            .navigationTitle("")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}

private struct PrivacyPolicyLink: ViewModifier {
    func body(content: Content) -> some View {
        if let url = ProConfig.privacyPolicy {
            content.subscriptionStorePolicyDestination(url: url, for: .privacyPolicy)
        } else {
            content
        }
    }
}
