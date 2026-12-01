import StoreKit
import SwiftUI

struct SpeakDuetSubscriptionView: View {
    @ObservedObject var subscription: SubscriptionManager
    @ObservedObject var access: TranslationAccessManager
    var isOnboarding = false
    @Environment(\.dismiss) private var dismiss
    @State private var showManageSubscriptions = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    SpeakDuetLogo(height: 96)
                    Text("Choose your plan").font(.largeTitle.bold()).multilineTextAlignment(.center)
                    Text("Both plans include spoken and typed translation. Your conversations stay on this iPhone.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    if access.state != .subscriptionRequired {
                        Text(access.state.message).font(.callout).multilineTextAlignment(.center)
                    }

                    if subscription.isEnabled, !SubscriptionManager.productIDs.isEmpty {
                        SubscriptionStoreView(productIDs: SubscriptionManager.productIDs)
                            .subscriptionStoreButtonLabel(.multiline)
                            .subscriptionStorePolicyDestination(url: legalURL("TERMS_URL") ?? URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!, for: .termsOfService)
                            .subscriptionStorePolicyDestination(for: .privacyPolicy) {
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 16) {
                                        Text("Speak Duet privacy").font(.title.bold())
                                        Text("Conversation audio and text are processed on this iPhone. Audio is never saved. Optional text history stays on this iPhone until you explicitly share or delete it.")
                                        Text("Optional Apple or Google sign-in shares account information with the selected provider and Firebase Authentication. Signing in does not upload conversation history. Apple manages purchases and subscription billing.")
                                        if let url = legalURL("PRIVACY_POLICY_URL") { Link("Read the full privacy policy", destination: url) }
                                    }.padding()
                                }
                            }
                        if let annual = subscription.products.first(where: { $0.subscription?.subscriptionPeriod.unit == .year }) {
                            let monthly = (annual.price / 12).formatted(annual.priceFormatStyle)
                            Text("\(annual.displayPrice) billed yearly (about \(monthly) per month).")
                                .font(.callout)
                        }
                        Text("Confirm with your Apple Account. After any free trial, your plan renews at the displayed price unless you cancel.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let error = subscription.errorMessage { Text(error).font(.footnote).foregroundStyle(.secondary) }
                    HStack {
                        Button("Restore purchases") { Task { await subscription.restore() } }
                            .accessibilityIdentifier("paywall.restore")
                        Button("Manage subscription") { showManageSubscriptions = true }
                    }.buttonStyle(.bordered).disabled(subscription.loadingState != .idle)
                    Button("Refresh access") {
                        Task { await subscription.refresh(); access.refresh() }
                    }
                    Text("A separate Speak Duet profile is optional. You can still read saved conversations when a subscription ends.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding()
            }
            .navigationTitle("Speak Duet")
            .toolbar {
                if !isOnboarding { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            }
        }
        .manageSubscriptionsSheet(isPresented: $showManageSubscriptions)
        .tint(TranslatorTheme.accent)
        .task { await subscription.refresh(); access.refresh() }
        .onChange(of: subscription.entitlement) { _, value in
            if value.hasPro && !isOnboarding { dismiss() }
        }
    }

    private func legalURL(_ key: String) -> URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              let url = URL(string: value), url.scheme == "https",
              let host = url.host, !host.contains("invalid"), !host.contains("REPLACE") else { return nil }
        return url
    }
}
