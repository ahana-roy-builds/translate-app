import StoreKit
import class SwiftUI.UIHostingController
import UIKit
@preconcurrency import StoreKitTest
import XCTest
@testable import LocalLingo

@MainActor
final class StoreKitCommerceTests: XCTestCase {
    func testPlanSelectionDefaultsToAnnualForNewSubscribers() {
        XCTAssertEqual(SpeakDuetPlanPicker.planID(
            available: ["monthly", "annual"], selected: nil, previous: nil, renewal: nil, annual: "annual"
        ), "annual")
    }

    func testPlanSelectionPrefersPreviousPlanAndHonorsManualSwitch() {
        let available = ["monthly", "annual"]
        XCTAssertEqual(SpeakDuetPlanPicker.planID(
            available: available, selected: nil, previous: "monthly", renewal: "annual", annual: "annual"
        ), "monthly")
        XCTAssertEqual(SpeakDuetPlanPicker.planID(
            available: available, selected: "annual", previous: "monthly", renewal: "monthly", annual: "annual"
        ), "annual")
    }

    func testPlanSelectionFallsBackWhenPreviousPlanIsUnavailable() {
        XCTAssertEqual(SpeakDuetPlanPicker.planID(
            available: ["annual"], selected: nil, previous: "monthly", renewal: nil, annual: "annual"
        ), "annual")
    }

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
        do {
            let transaction = try await session.buyProduct(identifier: annualID)
            let expiration = try XCTUnwrap(transaction.expirationDate)
            XCTAssertEqual(expiration.timeIntervalSince(transaction.purchaseDate), 7 * 24 * 3600, accuracy: 2)
        } catch StoreKitError.notEntitled where !session.disableDialogs {
            throw XCTSkip("StoreKitTest rejected the purchase and could not apply the session configuration on this runtime.")
        }
        await subscription.refresh()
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
        let savings = try XCTUnwrap(SpeakDuetPlanPicker.annualSavings(annual: annual, monthly: product))
        XCTAssertEqual(savings.formatted(.percent.precision(.fractionLength(0)).locale(Locale(identifier: "en_US"))), "44%")
        XCTAssertEqual(product.subscription?.subscriptionPeriod.unit, .month)
        XCTAssertEqual(annual.subscription?.subscriptionPeriod.unit, .year)
        XCTAssertEqual(product.subscription?.subscriptionGroupID, annual.subscription?.subscriptionGroupID)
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

@MainActor
private final class CommerceReporter: UsageReporting {
    var events: [UsageEvent] = []
    var fields: [[String: String]] = []

    func setCollection(_ mode: AnalyticsCollectionMode) {}
    func logBasic(_ metric: BasicMetric) {}
    func reset() {}
    func log(_ event: UsageEvent, parameters: [String: String]) {
        events.append(event)
        fields.append(parameters)
    }

    func outcomes(for event: UsageEvent) -> [String] {
        zip(events, fields).compactMap { $0 == event ? $1["outcome"] : nil }
    }
}

@MainActor
final class StoreKitAnalyticsTests: XCTestCase {
    private let reporter = CommerceReporter()
    private let suite = "StoreKitAnalyticsTests." + UUID().uuidString
    private var session: SKTestSession!
    private var manager: SubscriptionManager!
    private var analytics: ProductAnalytics!
    private var monthly: Product!

    override func setUp() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "LocalLingo", withExtension: "storekit"))
        session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.timeRate = .realTime
        guard session.disableDialogs else {
            throw XCTSkip("The StoreKitTest service did not apply its session configuration on this runtime.")
        }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        analytics = ProductAnalytics(defaults: defaults, reporter: reporter)
        analytics.setEnabled(true)
        manager = SubscriptionManager(isEnabled: true, defaults: defaults)
        manager.analytics = analytics
        await manager.refresh()
        monthly = try XCTUnwrap(manager.products.first { $0.id == "speakduet.monthly" })
    }

    override func tearDown() async throws {
        manager = nil
        session?.clearTransactions()
        session?.resetToDefaultState()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    // SKTestSession can return before the StoreKit 2 transaction cache updates.
    private func latestVerified(_ product: Product, matching predicate: (Transaction) -> Bool) async throws -> VerificationResult<Transaction> {
        let deadline = ContinuousClock.now + .seconds(8)
        repeat {
            if let result = await Transaction.latest(for: product.id),
               case .verified(let transaction) = result, predicate(transaction) { return result }
            try await Task.sleep(for: .milliseconds(50))
        } while ContinuousClock.now < deadline
        throw TransactionWaitError.transactionUnavailable
    }

    private enum TransactionWaitError: Error {
        case transactionUnavailable
    }

    func testSelectionAndTrialArePlanOnlyAndReplaysNeverConvert() async throws {
        manager.planSelected(monthly)
        manager.purchaseStarted(monthly)
        let transaction = try await session.buyProduct(identifier: monthly.id)
        let result = try await latestVerified(monthly) { $0.id == transaction.id }
        await manager.storePurchaseCompleted(monthly, .success(.success(result)))
        manager.observePurchaseUpdate(result)
        await manager.storePurchaseCompleted(monthly, .success(.success(result)))
        await manager.refresh()
        XCTAssertEqual(reporter.events, [.planSelected, .purchaseAttempt, .purchaseResult])
        let plan = UsagePlan.monthly.rawValue
        XCTAssertEqual(reporter.fields, [["plan": plan], ["plan": plan], ["plan": plan, "outcome": UsageOutcome.trial.rawValue]])
        XCTAssertTrue(manager.hasPro)
    }

    func testPendingApprovalConvertsOnceAcrossRelaunchAndRenewal() async throws {
        manager.purchaseStarted(monthly)
        await manager.storePurchaseCompleted(monthly, .success(.pending))
        XCTAssertEqual(reporter.outcomes(for: .purchaseResult), [UsageOutcome.pending.rawValue])
        manager = nil
        manager = SubscriptionManager(isEnabled: true, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        manager.analytics = analytics
        _ = try await session.buyProduct(identifier: monthly.id)
        // Wait for the production Transaction.updates listener before replaying it.
        for _ in 0..<100 where reporter.outcomes(for: .purchaseResult).count < 2 {
            try await Task.sleep(for: .milliseconds(50))
        }
        let original = try await latestVerified(monthly) { $0.reason == .purchase }
        manager.observePurchaseUpdate(original)
        try session.forceRenewalOfSubscription(productIdentifier: monthly.id)
        let renewal = try await latestVerified(monthly) { $0.reason == .renewal }
        manager.observePurchaseUpdate(renewal)
        await manager.refresh()
        XCTAssertEqual(reporter.outcomes(for: .purchaseResult), [UsageOutcome.pending.rawValue, UsageOutcome.trial.rawValue])
    }

    func testCancelledFailedAndUnverifiedCheckouts() async throws {
        manager.purchaseStarted(monthly)
        await manager.storePurchaseCompleted(monthly, .success(.userCancelled))
        manager.purchaseStarted(monthly)
        await manager.storePurchaseCompleted(monthly, .failure(StoreKitError.networkError(URLError(.notConnectedToInternet))))
        let transaction = try await session.buyProduct(identifier: monthly.id)
        manager.purchaseStarted(monthly)
        await manager.storePurchaseCompleted(monthly, .success(.success(.unverified(transaction, .invalidSignature))))
        XCTAssertEqual(reporter.outcomes(for: .purchaseResult),
                       [UsageOutcome.cancelled, .failure, .unverified].map(\.rawValue))
        XCTAssertEqual(reporter.events.filter { $0 == .purchaseAttempt }.count, 3)
    }

    func testConsentChangeSuppressesPendingAndInFlightResults() async throws {
        manager.purchaseStarted(monthly)
        await manager.storePurchaseCompleted(monthly, .success(.pending))
        analytics.setEnabled(false)
        analytics.setEnabled(true)
        let transaction = try await session.buyProduct(identifier: monthly.id)
        manager.observePurchaseUpdate(.verified(transaction))
        manager.purchaseStarted(monthly)
        analytics.setEnabled(false)
        analytics.setEnabled(true)
        await manager.storePurchaseCompleted(monthly, .success(.success(.verified(transaction))))
        analytics.setEnabled(false)
        manager.purchaseStarted(monthly)
        analytics.setEnabled(true)
        await manager.storePurchaseCompleted(monthly, .success(.userCancelled))
        XCTAssertEqual(reporter.events, [.purchaseAttempt, .purchaseResult, .purchaseAttempt])
        XCTAssertEqual(reporter.outcomes(for: .purchaseResult), [UsageOutcome.pending.rawValue])
    }

    func testRestoreAndRefreshNeverConvertExistingPurchase() async throws {
        await manager.restore()
        let transaction = try await session.buyProduct(identifier: monthly.id)
        await manager.refresh()
        await manager.restore()
        manager.observePurchaseUpdate(.verified(transaction))
        try await session.setSimulatedError(.generic(.userCancelled), forAPI: .appStoreSync)
        await manager.restore()
        try await session.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .appStoreSync)
        await manager.restore()
        XCTAssertEqual(reporter.events, Array(repeating: .restoreResult, count: 4))
        XCTAssertEqual(reporter.outcomes(for: .restoreResult),
                       [UsageOutcome.noEntitlement, .restored, .cancelled, .failure].map(\.rawValue))
        XCTAssertEqual(reporter.fields.dropFirst().first?["plan"], UsagePlan.monthly.rawValue)
    }

    func testPendingAttemptIgnoresExistingPurchaseAndRenewal() async throws {
        let original = try await session.buyProduct(identifier: monthly.id)
        manager.purchaseStarted(monthly)
        await manager.storePurchaseCompleted(monthly, .success(.pending))
        manager.observePurchaseUpdate(.verified(original))
        try session.forceRenewalOfSubscription(productIdentifier: monthly.id)
        let renewal = try await latestVerified(monthly) { $0.reason == .renewal }
        manager.observePurchaseUpdate(renewal)
        await manager.refresh()
        await manager.restore()
        manager.observePurchaseUpdate(renewal)
        XCTAssertEqual(reporter.outcomes(for: .purchaseResult), [UsageOutcome.pending.rawValue])
        XCTAssertEqual(reporter.outcomes(for: .restoreResult), [UsageOutcome.restored.rawValue])
    }

    func testResubscribeAfterExpiredTrialReportsPaidAnnualPurchase() async throws {
        _ = try await session.buyProduct(identifier: monthly.id)
        try session.expireSubscription(productIdentifier: monthly.id)
        let previous = await manager.mostRecentPurchasedPlanID()
        XCTAssertEqual(previous, monthly.id)
        let annual = try XCTUnwrap(manager.products.first { $0.id == "speakduet.annual" })
        manager.purchaseStarted(annual)
        let transaction = try await session.buyProduct(identifier: annual.id)
        let result = try await latestVerified(annual) { $0.id == transaction.id }
        await manager.storePurchaseCompleted(annual, .success(.success(result)))
        XCTAssertEqual(reporter.events, [.purchaseAttempt, .purchaseResult])
        XCTAssertEqual(reporter.fields.last, ["plan": UsagePlan.annual.rawValue, "outcome": UsageOutcome.paid.rawValue])
    }
}

@MainActor
final class PaywallPresentationTests: XCTestCase {
    func testCoverAndReturnDoesNotRepeatPresentationButReopeningDoes() async throws {
        let reporter = CommerceReporter()
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = SubscriptionManager()
        manager.analytics = ProductAnalytics(defaults: defaults, reporter: reporter)
        manager.analytics?.setEnabled(true)
        let access = TranslationAccessManager(subscription: manager, isRequired: true, runsTimer: false)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let presenter = UIViewController()
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        func showPaywall() async -> UIViewController {
            let controller = UIHostingController(rootView: SpeakDuetSubscriptionView(subscription: manager, access: access))
            await withCheckedContinuation { continuation in
                presenter.present(controller, animated: false) { continuation.resume() }
            }
            return controller
        }

        let paywall = await showPaywall()
        let cover = UIViewController()
        cover.modalPresentationStyle = .fullScreen
        await withCheckedContinuation { continuation in
            paywall.present(cover, animated: false) { continuation.resume() }
        }
        await withCheckedContinuation { continuation in
            cover.dismiss(animated: false) { continuation.resume() }
        }
        XCTAssertEqual(reporter.events, [.paywallPresented])
        await withCheckedContinuation { continuation in
            paywall.dismiss(animated: false) { continuation.resume() }
        }
        _ = await showPaywall()
        XCTAssertEqual(reporter.events, [.paywallPresented, .paywallPresented])
        XCTAssertEqual(reporter.fields, [[:], [:]])
    }
}
