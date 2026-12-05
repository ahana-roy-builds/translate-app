import Combine
import Foundation
import XCTest
@testable import LocalLingo

@MainActor
final class TranslationAccessTests: XCTestCase {
    private final class Entitlements: SubscriptionEntitlementObserving {
        let subject = CurrentValueSubject<ProEntitlement, Never>(ProEntitlement())
        var entitlementUpdates: AnyPublisher<ProEntitlement, Never> { subject.eraseToAnyPublisher() }
    }

    func testNewAndReturningUnsubscribedUsersAlwaysRequireAPurchase() {
        let subscription = Entitlements()
        for _ in 0..<2 {
            let access = TranslationAccessManager(subscription: subscription, isRequired: true, runsTimer: false)
            XCTAssertEqual(access.state, .subscriptionRequired)
            XCTAssertThrowsError(try access.authorizeTranslation())
            XCTAssertTrue(access.requestsPaywall)
        }
    }

    func testConversationPreviewIsConsumedAcrossLaunchesOnlyWhenRecorded() throws {
        let suite = "SpeakDuet.PreviewTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let subscription = Entitlements()
        let access = TranslationAccessManager(subscription: subscription, isRequired: true,
                                              runsTimer: false, previewDefaults: defaults)
        XCTAssertTrue(access.beginConversationPreview())
        XCTAssertTrue(access.beginConversationPreview())
        access.recordConversationPreviewUse()

        let reopened = TranslationAccessManager(subscription: subscription, isRequired: true,
                                                runsTimer: false, previewDefaults: defaults)
        XCTAssertFalse(reopened.beginConversationPreview())
        XCTAssertThrowsError(try reopened.authorizeTranslation())
        XCTAssertTrue(reopened.requestsPaywall)
    }

    func testPaywallResumesPendingActionOnceOnlyAfterAccessIsVerified() {
        let subscription = Entitlements()
        let access = TranslationAccessManager(subscription: subscription, isRequired: true, runsTimer: false)
        var resumes = 0
        access.resumeAfterPurchase { resumes += 1 }
        access.paywallDidDismiss()
        XCTAssertEqual(resumes, 0)

        access.resumeAfterPurchase { resumes += 1 }
        subscription.subject.send(ProEntitlement(state: .active, expirationDate: .distantFuture))
        access.paywallDidDismiss()
        access.paywallDidDismiss()
        XCTAssertEqual(resumes, 1)
    }

    func testTrialRenewalGraceExpiryAndRevocationFollowStoreKit() {
        let subscription = Entitlements()
        var now = Date()
        let access = TranslationAccessManager(subscription: subscription, isRequired: true,
                                              now: { now }, runsTimer: false)
        let trialEnd = now.addingTimeInterval(7 * 24 * 3600)
        subscription.subject.send(ProEntitlement(state: .active, expirationDate: trialEnd, isTrial: true))
        XCTAssertEqual(access.state, .subscribed(until: trialEnd, isTrial: true))
        XCTAssertNoThrow(try access.authorizeTranslation())
        now = trialEnd
        XCTAssertThrowsError(try access.authorizeTranslation())

        let paidEnd = now.addingTimeInterval(31 * 24 * 3600)
        subscription.subject.send(ProEntitlement(state: .active, expirationDate: paidEnd))
        XCTAssertEqual(access.state, .subscribed(until: paidEnd, isTrial: false))
        now = paidEnd
        let graceEnd = now.addingTimeInterval(3600)
        subscription.subject.send(ProEntitlement(state: .gracePeriod, expirationDate: graceEnd))
        XCTAssertEqual(access.state, .billingGrace(until: graceEnd))
        XCTAssertNoThrow(try access.authorizeTranslation())
        subscription.subject.send(ProEntitlement())
        XCTAssertThrowsError(try access.authorizeTranslation())
    }

    func testClockRollbackDoesNotReopenAnExpiredTrial() {
        let subscription = Entitlements()
        var now = Date()
        let expired = now
        let access = TranslationAccessManager(subscription: subscription, isRequired: true,
                                              now: { now }, runsTimer: false)
        subscription.subject.send(ProEntitlement(state: .active, expirationDate: expired, isTrial: true))
        XCTAssertThrowsError(try access.authorizeTranslation())
        now = now.addingTimeInterval(-3600)
        XCTAssertThrowsError(try access.authorizeTranslation())
        XCTAssertEqual(access.state, .clockChanged)
    }

    func testExistingVerifiedTrialKeepsItsSignedExpiration() {
        let subscription = Entitlements()
        let expiry = Date().addingTimeInterval(14 * 24 * 3600)
        subscription.subject.send(ProEntitlement(state: .active, expirationDate: expiry, isTrial: true))
        let access = TranslationAccessManager(subscription: subscription, isRequired: true, runsTimer: false)
        XCTAssertEqual(access.state, .subscribed(until: expiry, isTrial: true))
    }

    func testDisabledEnforcementRemainsUnrestricted() {
        let access = TranslationAccessManager(subscription: Entitlements(), isRequired: false, runsTimer: false)
        XCTAssertEqual(access.state, .unrestricted)
        XCTAssertNoThrow(try access.authorizeTranslation())
    }

    func testPriceLoadingFailurePreservesEntitlementButVerifiedLossRemovesIt() async {
        var verified = ProEntitlement(state: .active, expirationDate: Date().addingTimeInterval(3600))
        let subscription = SubscriptionManager(
            isEnabled: true,
            productLoader: { _ in throw URLError(.notConnectedToInternet) },
            entitlementLoader: { verified }
        )
        await subscription.refresh()
        XCTAssertTrue(subscription.hasPro)
        XCTAssertNotNil(subscription.errorMessage)
        verified = ProEntitlement()
        await subscription.refresh()
        XCTAssertFalse(subscription.hasPro, "A previously paid state must not survive a verified absence of entitlement")
    }
}
