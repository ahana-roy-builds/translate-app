import Combine
import Foundation
import StoreKit

struct ProEntitlement: Equatable, Sendable {
    enum State: String, Equatable, Sendable { case inactive, active, gracePeriod }
    var state: State = .inactive
    var productID: String?
    var signedTransaction: String?
    var expirationDate: Date?
    var isTrial = false
    var willAutoRenew: Bool?
    var hasPro: Bool { state == .active || state == .gracePeriod }
}

@MainActor
protocol SubscriptionEntitlementObserving: AnyObject {
    var entitlementUpdates: AnyPublisher<ProEntitlement, Never> { get }
}

@MainActor
final class SubscriptionManager: ObservableObject, SubscriptionEntitlementObserving {
    enum LoadingState: Equatable { case idle, loadingProducts, purchasing(String), restoring }

    private static func configuredID(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              !value.isEmpty, !value.contains("REPLACE") else { return nil }
        return value
    }

    private static let annualID = configuredID("STOREKIT_ANNUAL_PRODUCT_ID")
    private static let monthlyID = configuredID("STOREKIT_MONTHLY_PRODUCT_ID")
    static var productIDs: [String] { [annualID, monthlyID].compactMap { $0 } }

    private static func plan(for productID: String) -> UsagePlan? {
        if productID == annualID { return .annual }
        if productID == monthlyID { return .monthly }
        return nil
    }

    var analytics: ProductAnalytics?
    private var consentRevision: Int? {
        guard let analytics, analytics.isEnabled else { return nil }
        return analytics.consentRevision
    }

    private struct PurchaseAttempt {
        let started = Date()
        let revision: Int
        var earlyUpdate: VerificationResult<Transaction>?
    }

    private var attempts: [Product.ID: PurchaseAttempt] = [:]
    // Used only in memory to deduplicate StoreKit callbacks in this process.
    private var countedTransactions: Set<UInt64> = []
    private let defaults: UserDefaults

    // Ask to Buy may complete on a later launch. Keep the request date and consent
    // revision per plan on device. Never infer a request from the user's current entitlement.
    private func pendingKey(for plan: UsagePlan) -> String {
        switch plan {
        case .monthly: "storekit.pendingMonthlyPurchaseDate"
        case .annual: "storekit.pendingAnnualPurchaseDate"
        }
    }

    @Published private(set) var products: [Product] = []
    @Published private(set) var entitlement = ProEntitlement()
    @Published private(set) var loadingState: LoadingState = .idle
    @Published var errorMessage: String?
    @Published private(set) var eligibleIntroductoryProductIDs: Set<String> = []
    @Published private(set) var hasCheckedEntitlements = false

    var hasPro: Bool { entitlement.hasPro }
    var entitlementJWS: String? { entitlement.signedTransaction }
    var entitlementUpdates: AnyPublisher<ProEntitlement, Never> { $entitlement.eraseToAnyPublisher() }
    let isEnabled: Bool

    func mostRecentPurchasedPlanID() async -> Product.ID? {
        guard isEnabled else { return nil }
        var latestPurchase: Transaction?
        for productID in Self.productIDs {
            guard case let .verified(transaction)? = await Transaction.latest(for: productID),
                  transaction.ownershipType == .purchased,
                  transaction.revocationDate == nil else { continue }
            if transaction.purchaseDate > (latestPurchase?.purchaseDate ?? .distantPast) {
                latestPurchase = transaction
            }
        }
        return latestPurchase?.productID
    }

    private var updatesTask: Task<Void, Never>?
    private var storefrontTask: Task<Void, Never>?
    private let operationGate = SubscriptionOperationGate()
    private var operationGeneration = 0
    private let productLoader: ([String]) async throws -> [Product]
    private let entitlementLoader: (() async -> ProEntitlement)?

    init(isEnabled: Bool = false,
         defaults: UserDefaults = .standard,
         productLoader: @escaping ([String]) async throws -> [Product] = { try await Product.products(for: $0) },
         entitlementLoader: (() async -> ProEntitlement)? = nil) {
        self.defaults = defaults
        self.isEnabled = isEnabled
        self.productLoader = productLoader
        self.entitlementLoader = entitlementLoader
        guard isEnabled else { return }

        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                self?.observePurchaseUpdate(update)
                await self?.refresh()
                if case let .verified(transaction) = update { await transaction.finish() }
            }
        }
        storefrontTask = Task { [weak self] in
            for await _ in Storefront.updates { await self?.refresh() }
        }
        Task { await refresh() }
    }

    deinit { updatesTask?.cancel(); storefrontTask?.cancel() }

    func refresh() async {
        guard isEnabled else {
            resetDisabledState()
            return
        }
        await operationGate.acquire()
        operationGeneration += 1
        let generation = operationGeneration
        defer { Task { await operationGate.release() } }
        errorMessage = nil
        loadingState = .loadingProducts
        // The local verified transaction sequence does not depend on fetching
        // product prices. An offline pricing failure must not lock out a buyer.
        entitlement = await readEntitlement()
        hasCheckedEntitlements = true
        do {
            products = try await productLoader(Self.productIDs).sorted { $0.price < $1.price }
            var eligible: Set<String> = []
            for product in products {
                if let info = product.subscription, info.introductoryOffer != nil,
                   await info.isEligibleForIntroOffer { eligible.insert(product.id) }
            }
            eligibleIntroductoryProductIDs = eligible
        } catch {
            guard generation == operationGeneration else { return }
            errorMessage = "The App Store could not load pricing. Existing verified access is still available until its expiration. Reconnect to purchase or check a renewal."
        }
        loadingState = .idle
    }

    func purchase(_ product: Product) async {
        guard isEnabled else {
            resetDisabledState()
            return
        }
        await operationGate.acquire()
        operationGeneration += 1
        defer { Task { await operationGate.release() } }
        errorMessage = nil
        loadingState = .purchasing(product.id)
        defer { loadingState = .idle }
        purchaseStarted(product)
        let result: Result<Product.PurchaseResult, Error>
        do { result = .success(try await product.purchase()) }
        catch { result = .failure(error) }
        await applyPurchaseResult(product, result)
    }

    func planSelected(_ product: Product) {
        guard let plan = Self.plan(for: product.id) else { return }
        analytics?.record(.planSelected, plan: plan)
    }

    func purchaseStarted(_ product: Product) {
        guard let plan = Self.plan(for: product.id), let revision = consentRevision else { return }
        attempts[product.id] = PurchaseAttempt(revision: revision)
        analytics?.record(.purchaseAttempt, plan: plan)
    }

    func storePurchaseCompleted(_ product: Product, _ result: Result<Product.PurchaseResult, Error>) async {
        await operationGate.acquire()
        defer { Task { await operationGate.release() } }
        errorMessage = nil
        await applyPurchaseResult(product, result)
    }

    private func applyPurchaseResult(_ product: Product, _ result: Result<Product.PurchaseResult, Error>) async {
        let attempt = attempts.removeValue(forKey: product.id)
        let plan = Self.plan(for: product.id)
        let hasConsent = attempt.map { $0.revision == consentRevision } ?? false
        func report(_ outcome: UsageOutcome) {
            if hasConsent, let plan { analytics?.record(.purchaseResult, outcome: outcome, plan: plan) }
        }

        switch result {
        case .success(.success(.verified(let transaction))):
            if hasConsent, transaction.productID == product.id, let plan {
                recordConversion(transaction, plan: plan)
            }
            var updated = await readEntitlement()
            // The purchase callback can arrive before either StoreKit lookup is current.
            // Recheck active, verified purchases before returning control to the paywall.
            if transaction.productID == product.id, transaction.revocationDate == nil,
               !transaction.isUpgraded, transaction.ownershipType == .purchased,
               let expiration = transaction.expirationDate, expiration > Date() {
                for delay in [100, 250, 500, 1_000] where !updated.hasPro {
                    do { try await Task.sleep(for: .milliseconds(delay)) } catch { break }
                    updated = await readEntitlement()
                }
            }
            entitlement = updated
            hasCheckedEntitlements = true
            await transaction.finish()
        case .success(.success(.unverified)):
            report(.unverified)
            errorMessage = "The App Store transaction could not be verified."
            entitlement = await readEntitlement()
        case .success(.pending):
            if hasConsent, let attempt, let plan {
                defaults.set(["started": attempt.started, "revision": attempt.revision], forKey: pendingKey(for: plan))
                report(.pending)
                if let update = attempt.earlyUpdate { observePurchaseUpdate(update) }
            }
            errorMessage = "Purchase approval is pending."
        case .success(.userCancelled):
            report(.cancelled)
        case .failure(let error):
            report(Self.errorOutcome(error))
            entitlement = await readEntitlement()
            errorMessage = error.localizedDescription
        @unknown default:
            report(.failure)
            errorMessage = "The App Store returned an unknown purchase state."
        }
    }

    private static func errorOutcome(_ error: Error) -> UsageOutcome {
        if case StoreKitError.userCancelled = error { return .cancelled }
        if (error as? SKError)?.code == .paymentCancelled { return .cancelled }
        return .failure
    }

    func observePurchaseUpdate(_ update: VerificationResult<Transaction>) {
        // Unverified data may identify a pending request for error reporting.
        // Only the verified branch can unlock access or report a conversion.
        let transaction = update.unsafePayloadValue
        guard let plan = Self.plan(for: transaction.productID),
              loadingState != .restoring, transaction.reason == .purchase,
              transaction.ownershipType == .purchased, transaction.revocationDate == nil,
              !transaction.isUpgraded, !countedTransactions.contains(transaction.id) else { return }
        let key = pendingKey(for: plan)
        if let pending = defaults.dictionary(forKey: key), let since = pending["started"] as? Date,
           transaction.purchaseDate >= since {
            defaults.removeObject(forKey: key)
            guard let revision = consentRevision, pending["revision"] as? Int == revision else { return }
            switch update {
            case .verified: recordConversion(transaction, plan: plan)
            case .unverified: analytics?.record(.purchaseResult, outcome: .unverified, plan: plan)
            }
        } else if let attempt = attempts[transaction.productID], transaction.purchaseDate >= attempt.started {
            // StoreKit may schedule its listener before the pending callback.
            attempts[transaction.productID]?.earlyUpdate = update
        }
    }

    private func recordConversion(_ transaction: Transaction, plan: UsagePlan) {
        guard transaction.reason == .purchase, transaction.ownershipType == .purchased,
              transaction.revocationDate == nil, !transaction.isUpgraded,
              let expiration = transaction.expirationDate, expiration > Date(),
              countedTransactions.insert(transaction.id).inserted else { return }
        defaults.removeObject(forKey: pendingKey(for: plan))
        analytics?.record(.purchaseResult, outcome: transaction.offer?.paymentMode == .freeTrial ? .trial : .paid, plan: plan)
    }

    func restore() async {
        guard isEnabled else {
            resetDisabledState()
            return
        }
        let revision = consentRevision
        await operationGate.acquire()
        operationGeneration += 1
        let generation = operationGeneration
        defer { Task { await operationGate.release() } }
        errorMessage = nil
        loadingState = .restoring
        defer { loadingState = .idle }
        do {
            try await AppStore.sync()
            let updated = await readEntitlement()
            guard generation == operationGeneration else { return }
            entitlement = updated
            hasCheckedEntitlements = true
            let restoredPlan = updated.productID.flatMap(Self.plan(for:))
            if let restoredPlan, updated.hasPro {
                defaults.removeObject(forKey: pendingKey(for: restoredPlan))
            }
            if let revision, revision == consentRevision {
                analytics?.record(.restoreResult, outcome: updated.hasPro ? .restored : .noEntitlement, plan: restoredPlan)
            }
            if !updated.hasPro { errorMessage = "No active Speak Duet subscription was found." }
        } catch {
            guard generation == operationGeneration else { return }
            if let revision, revision == consentRevision {
                analytics?.record(.restoreResult, outcome: Self.errorOutcome(error))
            }
            entitlement = await readEntitlement()
            errorMessage = error.localizedDescription
        }
    }

    private func readEntitlement() async -> ProEntitlement {
        if let entitlementLoader { return await entitlementLoader() }
        return await currentEntitlement()
    }

    private func currentEntitlement() async -> ProEntitlement {
        var candidates: [ProEntitlement] = []
        var groups: Set<String> = []
        let now = Date()
        for await result in Transaction.currentEntitlements {
            guard case let .verified(transaction) = result,
                  Self.productIDs.contains(transaction.productID),
                  transaction.revocationDate == nil, !transaction.isUpgraded,
                  transaction.ownershipType != .familyShared else { continue }
            if let group = transaction.subscriptionGroupID { groups.insert(group) }
            if let expiry = transaction.expirationDate, expiry > now {
                candidates.append(ProEntitlement(
                    state: .active, productID: transaction.productID,
                    signedTransaction: result.jwsRepresentation,
                    expirationDate: expiry,
                    isTrial: transaction.offer?.paymentMode == .freeTrial
                ))
            } else if entitlement.state == .gracePeriod,
                      entitlement.signedTransaction == result.jwsRepresentation,
                      let graceEnd = entitlement.expirationDate, graceEnd > now {
                // Preserve already verified grace only while the same current
                // transaction is still present and its known grace hasn't ended.
                candidates.append(entitlement)
            }
        }
        // Immediately after purchase or restore, the signed group status can
        // update before currentEntitlements. Discover the group independently.
        if groups.isEmpty {
            groups.formUnion(products.compactMap { $0.subscription?.subscriptionGroupID })
            if groups.isEmpty {
                for id in Self.productIDs {
                    if let result = await Transaction.latest(for: id), case let .verified(transaction) = result,
                       let group = transaction.subscriptionGroupID { groups.insert(group) }
                }
            }
        }
        // Status supplies the signed renewal deadline when a transaction's
        // paid period has ended but Apple has granted billing grace.
        for group in groups {
            guard let statuses = try? await Product.SubscriptionInfo.status(for: group) else { continue }
            for status in statuses {
                guard case let .verified(transaction) = status.transaction,
                      Self.productIDs.contains(transaction.productID) else { continue }
                candidates.removeAll { $0.productID == transaction.productID }
                guard status.state == .subscribed || status.state == .inGracePeriod,
                      case let .verified(renewal) = status.renewalInfo,
                      transaction.revocationDate == nil, !transaction.isUpgraded,
                      transaction.ownershipType != .familyShared,
                      Self.productIDs.contains(transaction.productID) else { continue }
                let expiration = status.state == .inGracePeriod
                    ? renewal.gracePeriodExpirationDate : transaction.expirationDate
                guard let expiration, expiration > now else { continue }
                candidates.append(ProEntitlement(
                    state: status.state == .inGracePeriod ? .gracePeriod : .active,
                    productID: transaction.productID,
                    signedTransaction: status.transaction.jwsRepresentation,
                    expirationDate: expiration,
                    isTrial: transaction.offer?.paymentMode == .freeTrial,
                    willAutoRenew: renewal.willAutoRenew
                ))
            }
        }
        return candidates.max { ($0.expirationDate ?? .distantPast) < ($1.expirationDate ?? .distantPast) } ?? ProEntitlement()
    }

    private func resetDisabledState() {
        products = []
        eligibleIntroductoryProductIDs = []
        hasCheckedEntitlements = true
        entitlement = ProEntitlement()
        loadingState = .idle
        errorMessage = nil
    }
}

private actor SubscriptionOperationGate {
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !locked { locked = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty { locked = false }
        else { waiters.removeFirst().resume() }
    }
}
