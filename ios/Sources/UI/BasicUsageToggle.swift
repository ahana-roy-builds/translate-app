import SwiftUI

extension EnvironmentValues {
    @Entry var basicUsageCounts: BasicUsageCounts?
}

struct AnalyticsSwitchList: View {
    @Binding var basic: Bool
    @Binding var advanced: Bool
    let location: String
    @State private var showsDetails = false

    private var policyURL: URL? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: "PRIVACY_POLICY_URL") as? String,
              var components = URLComponents(string: text), components.scheme == "https" else { return nil }
        components.fragment = "analytics"
        return components.url
    }

    var body: some View {
        Group {
            Toggle("Basic Analytics", isOn: $basic)
                .accessibilityIdentifier("\(location).basicCounts")
                .frame(minHeight: 48)
            Toggle("Advanced Analytics", isOn: $advanced)
                .accessibilityIdentifier("\(location).usageSharing")
                .frame(minHeight: 48)
            DisclosureGroup("Privacy details", isExpanded: $showsDetails) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("With Basic, Google receives individual events, such as opening History, so we can count how often features are used.")
                    Text("With Advanced, Google uses an installation ID to connect activity across sessions, including language pairs and subscription actions. If both are on, Basic events can be linked too.")
                    if let policyURL { Link("Read the privacy policy", destination: policyURL) }
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 8)
            }
            .padding(.vertical, 10)
        }
        .font(.headline)
    }
}

private struct CountedPresentation: ViewModifier {
    @Environment(\.basicUsageCounts) private var counts
    @State private var id = UUID()
    let screen: CountedScreen

    func body(content: Content) -> some View {
        content.onAppear { counts?.present(screen, id: id) }
            .onDisappear { counts?.dismiss(id) }
    }
}

extension View {
    func countedScreen(_ screen: CountedScreen) -> some View { modifier(CountedPresentation(screen: screen)) }
}
