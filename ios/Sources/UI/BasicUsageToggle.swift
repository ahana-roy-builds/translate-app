import SwiftUI

extension EnvironmentValues {
    @Entry var basicUsageCounts: BasicUsageCounts?
}

struct BasicUsageToggle: View {
    @ObservedObject var counts: BasicUsageCounts
    let identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Share basic usage counts", isOn: Binding(get: { counts.enabled }, set: counts.choose))
                .font(.headline)
                .accessibilityIdentifier(identifier)
            Text("Help us count screen visits and successful conversations. Counts exclude audio, text and language pairs.")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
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
