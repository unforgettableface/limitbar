import Foundation
import LimitBarKit
import WebKit
import XCTest
@testable import LimitBar

final class AccountSessionTests: XCTestCase {
    func testLegacyStoreAndSelectedAccountSurviveRelaunch() throws {
        let suite = "RoomiesAccountFixture.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacyStore = UUID()
        defaults.set(legacyStore.uuidString, forKey: "provider.cursor.store")
        var accounts = CollectorAccounts.load(defaults: defaults)
        let extra = accounts.add(for: .cursor)
        let extraStore = try XCTUnwrap(ProviderSettings.storeID(.cursor, create: true, account: extra, defaults: defaults))
        XCTAssertNotEqual(extraStore, legacyStore)
        accounts.save(defaults: defaults)

        var reloaded = CollectorAccounts.load(defaults: defaults)
        XCTAssertEqual(reloaded.selected(for: .cursor), extra)
        XCTAssertEqual(ProviderSettings.storeID(.cursor, create: false, defaults: defaults), legacyStore)
        XCTAssertEqual(ProviderSettings.storeID(.cursor, create: false, account: extra, defaults: defaults), extraStore)
        reloaded.remove(extra, for: .cursor)
        reloaded.save(defaults: defaults)
        XCTAssertEqual(CollectorAccounts.load(defaults: defaults).selected(for: .cursor), Vendor.cursor.legacyAccount)
        XCTAssertEqual(ProviderSettings.storeID(.cursor, create: false, defaults: defaults), legacyStore)
    }

    @MainActor
    func testPersistentWebKitStoresIsolateAndRemoveOneSession() async throws {
        let first = UUID()
        let second = UUID()
        var firstStore: WKWebsiteDataStore? = WKWebsiteDataStore(forIdentifier: first)
        var secondStore: WKWebsiteDataStore? = WKWebsiteDataStore(forIdentifier: second)
        let firstCookie = try cookie("first")
        let secondCookie = try cookie("second")
        await firstStore?.httpCookieStore.setCookie(firstCookie)
        await secondStore?.httpCookieStore.setCookie(secondCookie)
        let a = await firstStore?.httpCookieStore.allCookies()
        let b = await secondStore?.httpCookieStore.allCookies()
        XCTAssertEqual(a?.map(\.value), ["first"])
        XCTAssertEqual(b?.map(\.value), ["second"])

        // Drop the backing store before deleting that UUID, exactly as sign-out releases the web view.
        firstStore = nil
        let firstRemovalError = await remove(first)
        let remaining = await secondStore?.httpCookieStore.allCookies()
        secondStore = nil
        let secondRemovalError = await remove(second)
        XCTAssertNil(firstRemovalError)
        XCTAssertNil(secondRemovalError)
        XCTAssertEqual(remaining?.map(\.value), ["second"])
    }

    @MainActor
    func testWebFetcherCancelHandlesIdleMultiAccountSlotsSafely() {
        let primary = Vendor.cursor.legacyAccount
        let extra = ProviderAccountID(provider: ProviderID(Vendor.cursor.rawValue), slot: UUID())
        WebFetcher.cancel(primary)
        WebFetcher.cancel(extra)
    }

    private func cookie(_ value: String) throws -> HTTPCookie {
        try XCTUnwrap(HTTPCookie(properties: [
            .name: "roomies_fixture", .value: value, .domain: "roomies.example.com", .path: "/",
            .originURL: URL(string: "https://roomies.example.com/")!,
            .secure: "TRUE", .version: 0, .expires: Date().addingTimeInterval(600)
        ]))
    }

    @MainActor
    private func remove(_ id: UUID) async -> Error? {
        await withCheckedContinuation { continuation in
            WKWebsiteDataStore.remove(forIdentifier: id) { continuation.resume(returning: $0) }
        }
    }
}
