import StoreKit
import StoreKitTest
import XCTest
@testable import LimitBarCompanion

/// Runs the Roomies Pro purchase flow against Roomies.storekit (no App Store Connect needed): the product IDs in
/// ProConfig must exist in the file, a purchase must turn Pro on, and a refund must turn it off again.
@MainActor
final class ProStoreTests: XCTestCase {
    private var session: SKTestSession!

    override func setUp() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Roomies", withExtension: "storekit"))
        session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        await ProStore.shared.refreshEntitlement()
    }

    func testConfiguredProductsExistInStoreKitFile() async throws {
        let products = try await Product.products(for: ProConfig.productIDs)
        XCTAssertEqual(Set(products.map(\.id)), Set(ProConfig.productIDs))
        XCTAssertTrue(products.allSatisfy { $0.type == .autoRenewable })
    }

    func testProStoreLoadProductsLoadsLocalProductWithoutIssue() async {
        await ProStore.shared.loadProducts()
        XCTAssertEqual(ProStore.shared.products.map(\.id), [ProConfig.monthlyID, ProConfig.yearlyID])
        XCTAssertNil(ProStore.shared.loadIssue)
    }

    func testPurchaseRestoreAndRefundLifecycle() async throws {
        XCTAssertFalse(ProStore.shared.isPro)
        let beforeRestore = await ProStore.shared.restore(syncAccount: {})
        XCTAssertNotNil(beforeRestore)
        XCTAssertFalse(ProStore.shared.isPro)

        await ProStore.shared.loadProducts()
        let product = try XCTUnwrap(ProStore.shared.products.first { $0.id == ProConfig.monthlyID })
        let result = try await product.purchase()
        guard case .success(.verified(let t)) = result else { return XCTFail("purchase did not succeed: \(result)") }
        await t.finish()
        await ProStore.shared.refreshEntitlement()
        XCTAssertTrue(ProStore.shared.isPro)
        XCTAssertEqual(ProStore.shared.activeProductID, ProConfig.monthlyID)
        XCTAssertEqual(CompanionStore.shared.settings.storeEntitled, true)

        let activeRestore = await ProStore.shared.restore(syncAccount: {})
        XCTAssertNil(activeRestore)
        XCTAssertTrue(ProStore.shared.isPro)

        // A refund revokes the subscription; the test store applies it asynchronously, so give it a few seconds.
        try session.refundTransaction(identifier: UInt(t.id))
        for _ in 0..<20 {
            await ProStore.shared.refreshEntitlement()
            if !ProStore.shared.isPro { break }
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTAssertFalse(ProStore.shared.isPro)
        XCTAssertEqual(CompanionStore.shared.settings.storeEntitled, false)

        let postRefundRestore = await ProStore.shared.restore(syncAccount: {})
        XCTAssertNotNil(postRefundRestore)
        XCTAssertFalse(ProStore.shared.isPro)
    }
}
