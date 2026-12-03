import StoreKit
@preconcurrency import StoreKitTest
import XCTest
@testable import LocalLingo

@MainActor
final class StoreKitCommerceTests: XCTestCase {
    func testAnnualTrialUnlocksTranslationUntilExpiration() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "LocalLingo", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.timeRate = .realTime
        defer { session.clearTransactions(); session.resetToDefaultState() }

        let annualID = "speakduet.annual"
        let subscription = SubscriptionManager(isEnabled: true)
        var now = Date()
        let access = TranslationAccessManager(subscription: subscription, isRequired: true, now: { now }, runsTimer: false)
        await subscription.refresh()
        do {
            let transaction = try await session.buyProduct(identifier: annualID)
            let expiration = try XCTUnwrap(transaction.expirationDate)
            XCTAssertEqual(expiration.timeIntervalSince(transaction.purchaseDate), 7 * 24 * 3600, accuracy: 2)
        } catch StoreKitError.notEntitled where !session.disableDialogs {
            throw XCTSkip("StoreKitTest rejected the purchase and could not apply the session configuration on this runtime.")
        }
        await subscription.refresh()
        // A purchase injected by StoreKitTest can arrive through Transaction.updates
        // after buyProduct returns. Give the app's listener time to publish it.
        let deadline = ContinuousClock.now + .seconds(8)
        while subscription.entitlement.productID != annualID && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(subscription.entitlement.productID, annualID)
        XCTAssertTrue(subscription.entitlement.isTrial)
        XCTAssertNoThrow(try access.authorizeTranslation())

        let purchase = try XCTUnwrap(session.allTransactions().first { $0.productIdentifier == annualID })
        try session.disableAutoRenewForTransaction(identifier: purchase.identifier)
        let trialEnd = try XCTUnwrap(subscription.entitlement.expirationDate)
        now = trialEnd.addingTimeInterval(-1)
        XCTAssertNoThrow(try access.authorizeTranslation())
        now = trialEnd
        XCTAssertThrowsError(try access.authorizeTranslation())
    }

    func testMonthlyTrialPurchaseSurvivesPriceLoadingFailureAndExpires() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "LocalLingo", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.timeRate = .oneRenewalEveryThirtySeconds
        defer { session.clearTransactions(); session.resetToDefaultState() }

        // Some simulator/Xcode combinations cannot connect to the StoreKit
        // testing service (SKInternalErrorDomain 3). Verify that a test control
        // round-trips before treating absent products as an app failure.
        do {
            try await session.setSimulatedError(.generic(.notAvailableInStorefront), forAPI: .loadProducts)
            guard await session.simulatedError(forAPI: .loadProducts) != nil else {
                throw XCTSkip("The simulator StoreKitTest service cannot persist test controls. Run this integration test from an Xcode StoreKit debug session.")
            }
            try await session.setSimulatedError(nil, forAPI: .loadProducts)
        } catch let error as NSError where error.domain == "SKInternalErrorDomain" && error.code == 3 {
            throw XCTSkip("StoreKitTest service is unavailable: SKInternalErrorDomain 3.")
        }

        let subscription = SubscriptionManager(isEnabled: true)
        await subscription.refresh()
        let product = try XCTUnwrap(subscription.products.first { $0.id == "speakduet.monthly" })
        let annual = try XCTUnwrap(subscription.products.first { $0.id == "speakduet.annual" })
        XCTAssertEqual(product.price, Decimal(string: "8.99"))
        XCTAssertEqual(annual.price, Decimal(string: "59.99"))
        XCTAssertEqual(product.subscription?.subscriptionPeriod.unit, .month)
        XCTAssertEqual(annual.subscription?.subscriptionPeriod.unit, .year)
        XCTAssertEqual(product.subscription?.subscriptionGroupID, annual.subscription?.subscriptionGroupID)
        let annualPlan = try XCTUnwrap(PaywallPlan(product: annual, eligibleForTrial: true))
        let monthlyPlan = try XCTUnwrap(PaywallPlan(product: product, eligibleForTrial: true))
        XCTAssertEqual(annualPlan.billingPrice, "\(annual.displayPrice)/year")
        XCTAssertTrue(annualPlan.detail.contains((Decimal(5)).formatted(annual.priceFormatStyle)))
        XCTAssertEqual(annualPlan.savings(comparedWith: monthlyPlan), "Save 44%")
        XCTAssertNil(annualPlan.savings(comparedWith: nil))
        XCTAssertNil(monthlyPlan.savings(comparedWith: monthlyPlan))
        for plan in [annualPlan, monthlyPlan] {
            XCTAssertEqual(plan.actionTitle, "Start your 7-day free trial")
            XCTAssertTrue(plan.renewal.hasPrefix("Then \(plan.billingPrice)."))
            let returning = try XCTUnwrap(PaywallPlan(product: plan.product, eligibleForTrial: false))
            XCTAssertEqual(returning.actionTitle, "Subscribe")
            XCTAssertEqual(returning.renewal, "\(plan.billingPrice). Automatically renews unless canceled.")
        }
        for plan in [product, annual] {
            let offer = try XCTUnwrap(plan.subscription?.introductoryOffer)
            XCTAssertEqual(offer.paymentMode, .freeTrial)
            XCTAssertEqual(offer.period.value, 1)
            XCTAssertEqual(offer.period.unit, .week)
            let eligible = await plan.subscription?.isEligibleForIntroOffer
            XCTAssertEqual(subscription.eligibleIntroductoryProductIDs.contains(plan.id), eligible)
        }
        await subscription.purchase(product)
        XCTAssertTrue(subscription.hasPro)
        XCTAssertTrue(subscription.entitlement.isTrial)
        XCTAssertNotNil(subscription.entitlementJWS)
        let purchase = try XCTUnwrap(session.allTransactions().first { $0.productIdentifier == product.id })
        try session.disableAutoRenewForTransaction(identifier: purchase.identifier)

        try await session.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .loadProducts)
        await subscription.refresh()
        XCTAssertNotNil(subscription.errorMessage)
        XCTAssertTrue(subscription.products.isEmpty)
        XCTAssertTrue(subscription.eligibleIntroductoryProductIDs.isEmpty)
        XCTAssertTrue(subscription.hasPro, "Price loading failure erased an active verified transaction")

        try await session.setSimulatedError(nil, forAPI: .loadProducts)
        let expiry = try XCTUnwrap(subscription.entitlement.expirationDate)
        let remaining = expiry.timeIntervalSinceNow
        guard remaining < 60 else { return XCTFail("StoreKit did not accelerate the trial. Signed expiry: \(expiry)") }
        try await Task.sleep(for: .seconds(max(0, remaining) + 1))
        await subscription.refresh()
        XCTAssertFalse(subscription.hasPro)
    }
}
