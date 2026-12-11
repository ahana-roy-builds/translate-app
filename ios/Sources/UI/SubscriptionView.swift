import StoreKit
import SwiftUI

struct SpeakDuetSubscriptionView: View {
    @ObservedObject var subscription: SubscriptionManager
    @ObservedObject var access: TranslationAccessManager
    var managesSubscription = false
    @Environment(\.dismiss) private var dismiss
    @State private var recordedPresentation = false
    @State private var storeReloadID = UUID()
    @State private var selectedPlanID: Product.ID?
    @State private var previousPlanID: Product.ID?
    @State private var showAppleSubscriptions = false

    var body: some View {
        NavigationStack {
            Group {
                if subscription.isEnabled, !SubscriptionManager.productIDs.isEmpty {
                    subscriptionStore
                } else {
                    header
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if subscription.isEnabled, !SubscriptionManager.productIDs.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Restore Purchases") { Task { await subscription.restore() } }
                            .disabled(subscription.loadingState == .restoring)
                    }
                }
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                if managesSubscription {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Apple Billing") { showAppleSubscriptions = true }
                            .accessibilityHint("Manage or cancel your subscription in the App Store.")
                    }
                }
            }
            .manageSubscriptionsSheet(isPresented: $showAppleSubscriptions)
        }
        .tint(TranslatorTheme.accent)
        .countedScreen(.paywall)
        .onAppear {
            guard !recordedPresentation else { return }
            recordedPresentation = true
            subscription.analytics?.record(.paywallPresented)
        }
        .task {
            if managesSubscription {
                previousPlanID = await subscription.mostRecentPurchasedPlanID()
            }
            if subscription.products.isEmpty && subscription.loadingState == .idle {
                await subscription.refresh()
            }
        }
        .onChange(of: access.state.allowsTranslation) { _, allowed in
            if allowed { dismiss() }
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            SpeakDuetLogo(height: 64)
                .accessibilityIdentifier("paywall.logo")
            Text("Speak Duet Pro")
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Travel anywhere. Translate offline.")
                .font(.callout)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                benefit("Unlimited two-way voice conversations")
                benefit("Offline translation for supported languages")
                benefit("No ads")
            }
            .font(.subheadline)
            .multilineTextAlignment(.leading)
            .padding(.vertical, 4)

            Text("Both plans include all Pro features.")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            if access.state != .subscriptionRequired {
                Text(access.state.message).font(.callout)
            }
            if let error = subscription.errorMessage {
                Text(error).font(.footnote).foregroundStyle(.secondary)
            }
            if subscription.products.isEmpty && subscription.loadingState == .idle {
                Button("Try again") {
                    storeReloadID = UUID()
                    Task { await subscription.refresh() }
                }
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(maxWidth: 480)
    }

    private func benefit(_ title: LocalizedStringKey) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: "checkmark.circle")
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
        }
    }

    private var subscriptionStore: some View {
        SubscriptionStoreView(productIDs: SubscriptionManager.productIDs) {
            header
        }
        .id(storeReloadID)
        .subscriptionStoreControlStyle(SpeakDuetPlanPicker(
            selectedID: $selectedPlanID,
            preferredID: managesSubscription ? subscription.entitlement.productID ?? previousPlanID : nil,
            onSelect: subscription.planSelected
        ))
        .subscriptionStoreButtonLabel(.multiline)
        .storeButton(.hidden, for: .cancellation)
        .storeButton(.hidden, for: .restorePurchases)
        .onInAppPurchaseStart { product in
            subscription.purchaseStarted(product)
        }
        .onInAppPurchaseCompletion { product, result in
            await subscription.storePurchaseCompleted(product, result)
        }
        .subscriptionStorePolicyDestination(
            url: legalURL("TERMS_URL") ?? URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!,
            for: .termsOfService
        )
        .subscriptionStorePolicyDestination(
            url: legalURL("PRIVACY_POLICY_URL") ?? URL(string: "https://ahana-roy-builds.github.io/speak-duet-support/privacy.html")!,
            for: .privacyPolicy
        )
    }

    private func legalURL(_ key: String) -> URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              let url = URL(string: value), url.scheme == "https",
              let host = url.host, !host.contains("invalid"), !host.contains("REPLACE") else { return nil }
        return url
    }
}


struct SpeakDuetPlanPicker: SubscriptionStoreControlStyle {
    @Binding var selectedID: Product.ID?
    var preferredID: Product.ID? = nil
    let onSelect: @MainActor (Product) -> Void

    func makeBody(configuration: Configuration) -> some View {
        let options = configuration.options
        let currentID = configuration.autoRenewPreference?.id
        let defaultID = Self.planID(
            available: options.map(\.id), selected: selectedID, previous: preferredID,
            renewal: currentID, annual: options.first { $0.subscriptionPeriod?.unit == .year }?.id
        )
        let selectedOption = options.first { $0.id == defaultID }
        let selection = Binding<Configuration.Option?> {
            selectedOption
        } set: { option in
            let changed = option?.id != selectedOption?.id && option?.id != selectedID
            selectedID = option?.id
            if changed, let option { onSelect(option.subscription) }
        }
        let monthly = configuration.allOptions.first {
            $0.subscription?.subscriptionPeriod.unit == .month
                && $0.subscription?.subscriptionPeriod.value == 1
        }

        SubscriptionPicker(configuration, selection: selection) { option in
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    if option.subscriptionPeriod?.unit == .year {
                        Text("Annual").font(.headline)
                        Text("\(option.displayPrice) per year").foregroundStyle(.secondary)
                        if let monthly, let savings = Self.annualSavings(annual: option.subscription, monthly: monthly) {
                            Text("Save \(savings.formatted(.percent.precision(.fractionLength(0)))) vs. monthly")
                                .foregroundStyle(.tint)
                        }
                    } else {
                        Text("Monthly").font(.headline)
                        Text("\(option.displayPrice) per month").foregroundStyle(.secondary)
                        Text("Pay month to month").foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: option.isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(option.isSelected ? .isSelected : [])
        } confirmation: { option in
            VStack(spacing: 5) {
                if currentID == nil && Self.canUsePlanButton(option) {
                    let annual = option.subscriptionPeriod?.unit == .year
                    let freeTrial = option.activeOffer?.paymentMode == .freeTrial
                    Button {
                        option.subscribe()
                    } label: {
                        VStack(spacing: 2) {
                            Text(freeTrial ? "Start 7-day free trial" : annual ? "Subscribe annually" : "Subscribe monthly")
                                .font(.headline)
                            if freeTrial {
                                Text(annual ? "Then \(option.displayPrice)/year" : "Then \(option.displayPrice)/month")
                                    .font(.footnote)
                            } else {
                                Text(annual ? "\(option.displayPrice)/year" : "\(option.displayPrice)/month")
                                    .font(.footnote)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .accessibilityIdentifier("paywall.subscribe")
                } else {
                    SubscribeButton(option)
                        .accessibilityIdentifier("paywall.subscribe")
                }
                Text("Automatically renews unless canceled.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    static func planID(
        available: [Product.ID], selected: Product.ID?, previous: Product.ID?,
        renewal: Product.ID?, annual: Product.ID?
    ) -> Product.ID? {
        [selected, previous, renewal, annual].compactMap { $0 }
            .first(where: available.contains) ?? available.first
    }

    private static func canUsePlanButton(_ option: Configuration.Option) -> Bool {
        guard let period = option.subscriptionPeriod, period.value == 1,
              period.unit == .year || period.unit == .month else { return false }
        guard let offer = option.activeOffer else { return true }
        return offer.paymentMode == .freeTrial && offer.periodCount == 1
            && ((offer.period.unit == .week && offer.period.value == 1)
                || (offer.period.unit == .day && offer.period.value == 7))
    }

    static func annualSavings(annual: Product, monthly: Product) -> Decimal? {
        guard annual.subscription?.subscriptionPeriod.unit == .year,
              annual.subscription?.subscriptionPeriod.value == 1,
              monthly.subscription?.subscriptionPeriod.unit == .month,
              monthly.subscription?.subscriptionPeriod.value == 1,
              monthly.price > 0 else { return nil }
        let savings = 1 - annual.price / (monthly.price * 12)
        return savings >= Decimal(string: "0.01")! ? savings : nil
    }
}
