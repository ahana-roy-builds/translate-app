import StoreKit
import SwiftUI

struct PaywallPlan: Identifiable {
    let product: Product
    let isAnnual: Bool
    let freeTrialDuration: String?

    var id: String { product.id }
    var title: String { isAnnual ? "Annual plan" : "Monthly plan" }
    var billingPrice: String { "\(product.displayPrice)/\(isAnnual ? "year" : "month")" }
    var detail: String {
        if isAnnual {
            let equivalent = (product.price / 12).formatted(product.priceFormatStyle)
            return "About \(equivalent) per month, billed annually"
        }
        return "Billed monthly"
    }
    var actionTitle: String { freeTrialDuration.map { "Start your \($0) free trial" } ?? "Subscribe" }
    var renewal: String {
        "\(freeTrialDuration == nil ? "" : "Then ")\(billingPrice). Automatically renews unless canceled."
    }

    init?(product: Product, eligibleForTrial: Bool) {
        guard let info = product.subscription, info.subscriptionPeriod.value == 1 else { return nil }
        switch info.subscriptionPeriod.unit {
        case .year: isAnnual = true
        case .month: isAnnual = false
        default: return nil
        }
        self.product = product
        guard eligibleForTrial, let offer = info.introductoryOffer, offer.paymentMode == .freeTrial else {
            freeTrialDuration = nil
            return
        }
        let count = offer.period.value * offer.periodCount
        switch offer.period.unit {
        case .day: freeTrialDuration = "\(count)-day"
        case .week: freeTrialDuration = "\(count * 7)-day"
        case .month: freeTrialDuration = "\(count)-month"
        case .year: freeTrialDuration = "\(count)-year"
        @unknown default: freeTrialDuration = nil
        }
    }

    func savings(comparedWith monthly: PaywallPlan?) -> String? {
        guard isAnnual, let monthly, !monthly.isAnnual,
              product.priceFormatStyle.currencyCode == monthly.product.priceFormatStyle.currencyCode else { return nil }
        let fullYear = monthly.product.price * 12
        guard fullYear > 0 else { return nil }
        let discount = 1 - product.price / fullYear
        guard discount >= 0.005 else { return nil }
        let formatted = discount.formatted(.percent.precision(.fractionLength(0)).locale(product.priceFormatStyle.locale))
        return "Save \(formatted)"
    }
}

struct SpeakDuetSubscriptionView: View {
    @ObservedObject var subscription: SubscriptionManager
    @ObservedObject var access: TranslationAccessManager
    var isOnboarding = false
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: Product.ID?
    @State private var showManageSubscriptions = false
    @State private var showPrivacy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(spacing: 6) {
                        SpeakDuetLogo(height: 42)
                        Text("Speak Duet Pro").font(.title.bold()).accessibilityAddTraits(.isHeader)
                        Text("Speak freely. Connect across languages.")
                            .foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)

                    VStack(alignment: .leading, spacing: 11) {
                        ForEach(["Unlimited conversations", "Offline translation for supported languages",
                                 "Two-way voice translation", "No advertisements"], id: \.self) { benefit in
                            Label {
                                Text(benefit)
                            } icon: {
                                Image(systemName: "checkmark.circle").foregroundStyle(TranslatorTheme.success)
                            }
                        }
                    }
                    if access.state != .subscriptionRequired {
                        Text(access.state.message).font(.callout)
                    }
                    if subscription.hasPro {
                        Button("Manage subscription") { showManageSubscriptions = true }
                            .buttonStyle(.borderedProminent)
                    } else {
                        planPicker
                    }
                    if let error = subscription.errorMessage {
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 18) { footerLinks }
                        VStack { footerLinks }
                    }
                    .font(.footnote).frame(maxWidth: .infinity)
                }
                .frame(maxWidth: 500)
                .padding(.horizontal, 20).padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isOnboarding { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            }
        }
        .manageSubscriptionsSheet(isPresented: $showManageSubscriptions)
        .sheet(isPresented: $showPrivacy) { privacyPolicy }
        .tint(TranslatorTheme.accent)
        .task { await subscription.refresh(); access.refresh() }
        .onChange(of: subscription.entitlement) { _, value in
            if value.hasPro && !isOnboarding { dismiss() }
        }
    }

    @ViewBuilder private var planPicker: some View {
        let plans = subscription.products.compactMap {
            PaywallPlan(product: $0, eligibleForTrial: subscription.eligibleIntroductoryProductIDs.contains($0.id))
        }
        let annual = plans.first(where: \.isAnnual)
        let monthly = plans.first { !$0.isAnnual }
        if let selected = plans.first(where: { $0.id == selectedID }) ?? annual ?? monthly {
            VStack(spacing: 10) {
                ForEach([annual, monthly].compactMap { $0 }) { plan in
                    planCard(plan, selected: plan.id == selected.id, savings: plan.savings(comparedWith: monthly))
                }
            }
            .disabled(subscription.loadingState != .idle)

            VStack(spacing: 8) {
                Button {
                    Task { await subscription.purchase(selected.product) }
                } label: {
                    Text(subscription.loadingState == .purchasing(selected.id) ? "Confirming purchase…" : selected.actionTitle)
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(subscription.loadingState != .idle)
                .accessibilityIdentifier("paywall.purchase")
                Text(selected.renewal).font(.footnote).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).accessibilityIdentifier("paywall.renewal")
            }
        } else if subscription.loadingState == .loadingProducts {
            ProgressView("Loading plans…").frame(maxWidth: .infinity)
        } else {
            VStack(spacing: 8) {
                Text("Plans are unavailable right now.")
                Button("Try again") { Task { await subscription.refresh() } }
            }.frame(maxWidth: .infinity)
        }
    }

    private func planCard(_ plan: PaywallPlan, selected: Bool, savings: String?) -> some View {
        Button {
            selectedID = plan.id
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(plan.title).font(.headline)
                    Spacer(minLength: 4)
                    if let savings {
                        Text(savings).font(.caption.bold()).foregroundStyle(TranslatorTheme.success)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(TranslatorTheme.success.opacity(0.1), in: Capsule())
                    }
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(selected ? TranslatorTheme.accent : .secondary)
                        .accessibilityHidden(true)
                }
                Text(plan.billingPrice).font(.title2.bold())
                Text(plan.detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            .padding(14)
            .background(selected ? TranslatorTheme.softAccent : Color(uiColor: .secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(selected ? TranslatorTheme.accent : TranslatorTheme.edge, lineWidth: selected ? 2 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(plan.isAnnual ? "paywall.annual" : "paywall.monthly")
    }

    @ViewBuilder private var footerLinks: some View {
        Button("Restore purchases") { Task { await subscription.restore() } }
            .disabled(subscription.loadingState != .idle)
            .accessibilityIdentifier("paywall.restore")
        Link("Terms", destination: legalURL("TERMS_URL") ?? URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
        Button("Privacy") { showPrivacy = true }
    }

    private var privacyPolicy: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Conversation audio and text are processed on this iPhone. Audio is never saved. Optional text history stays on this iPhone until you explicitly share or delete it.")
                    Text("Optional Apple or Google sign-in shares account information with the selected provider and Firebase Authentication. Signing in does not upload conversation history. Apple manages purchases and subscription billing.")
                    if let url = legalURL("PRIVACY_POLICY_URL") { Link("Read the full privacy policy", destination: url) }
                }.padding()
            }
            .navigationTitle("Speak Duet privacy")
            .toolbar { Button("Done") { showPrivacy = false } }
        }
    }

    private func legalURL(_ key: String) -> URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              let url = URL(string: value), url.scheme == "https",
              let host = url.host, !host.contains("invalid"), !host.contains("REPLACE") else { return nil }
        return url
    }
}
