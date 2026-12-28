import Foundation
import StoreKit

/// The one place for Roomies Pro's App Store setup. These IDs must match, character for character:
/// the subscription group and products in App Store Connect, and Roomies.storekit (local testing).
/// See docs/selling.md.
enum ProConfig {
    /// Auto-renewable subscription in one subscription group ("Roomies Pro"). Product IDs are permanent once
    /// created in App Store Connect, so pick them before you create them there. To add a yearly plan later, create
    /// it in the same group and add its ID here and in Roomies.storekit.
    static let monthlyID = "roomies.pro.monthly"
    static let yearlyID = "roomies.pro.yearly"
    static let productIDs = [monthlyID, yearlyID]
    /// Independent 12-month non-renewing Founder's Pass SKU (StoreKit-only, no auto-charge,
    /// no shared unlock flag or external billing backend; subject to App Store Connect setup).
    static let foundersPassID = "roomies.pro.founders.1yr"
    static let foundersPassDuration: TimeInterval = 365 * 86_400
    static let allEntitledProductIDs = [monthlyID, yearlyID, foundersPassID]

    /// Apple's standard license agreement (used unless you add a custom EULA in App Store Connect).
    static let termsOfUse = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    /// Required by App Review for subscriptions; the paywall links here.
    static let privacyPolicy: URL? = URL(string: "https://github.com/unforgettableface/limitbar/blob/main/PRIVACY.md")
}

/// StoreKit 2: loads the Pro products, listens for transactions, and decides whether Pro is active.
/// The verdict is mirrored into the shared settings file (CompanionStore.setStoreEntitled) for the widgets.
@MainActor
final class ProStore: ObservableObject {
    static let shared = ProStore()

    @Published private(set) var products: [Product] = []
    @Published private(set) var isPro = false
    @Published private(set) var activeProductID: String?
    @Published private(set) var loadIssue: String?

    private var updates: Task<Void, Never>?

    private init() {
        // Renewals, refunds, Ask to Buy approvals and purchases made on another device arrive here.
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let t) = result { await t.finish() }
                await self?.refreshEntitlement()
            }
        }
    }

    func start() async {
        await loadProducts()
        await refreshEntitlement()
    }

    func loadProducts() async {
        do {
            let found = try await Product.products(for: ProConfig.productIDs)
            products = found.sorted { $0.price < $1.price }
            loadIssue = found.isEmpty ? "Roomies Pro isn't available from the App Store right now." : nil
        } catch {
            loadIssue = "Couldn't reach the App Store. \(error.localizedDescription)"
        }
    }

    /// Pro is on while any verified, unrevoked, unexpired Pro subscription or independent non-renewing
    /// Founder's Pass transaction is a current StoreKit entitlement.
    func refreshEntitlement() async {
        var active: String?
        let now = Date()
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result,
                  ProConfig.allEntitledProductIDs.contains(t.productID),
                  t.revocationDate == nil else { continue }
            if t.productID == ProConfig.foundersPassID {
                let expiry = t.expirationDate ?? t.purchaseDate.addingTimeInterval(ProConfig.foundersPassDuration)
                if expiry < now { continue }
                active = t.productID
                continue
            }
            if let end = t.expirationDate, end < now { continue }
            // The renewal state is the live answer: an expired or revoked subscription can linger in
            // currentEntitlements for a while after the App Store has ended it.
            if let status = await t.subscriptionStatus, status.state == .expired || status.state == .revoked { continue }
            active = t.productID
        }
        activeProductID = active
        isPro = active != nil
        CompanionStore.shared.setStoreEntitled(isPro)
    }

    /// Restore: asks the App Store to resync this Apple Account's purchases (may show a sign-in prompt).
    func restore(syncAccount: () async throws -> Void = { try await AppStore.sync() }) async -> String? {
        do {
            try await syncAccount()
            await refreshEntitlement()
            return isPro ? nil : "No active Roomies Pro subscription was found for this Apple Account."
        } catch {
            return error.localizedDescription
        }
    }

    var activeProductName: String? {
        guard let id = activeProductID else { return nil }
        if id == ProConfig.foundersPassID { return "Founder's Pass (1 yr)" }
        return products.first { $0.id == id }?.displayName ?? "Active"
    }
}
