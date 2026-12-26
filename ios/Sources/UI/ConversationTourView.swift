import SwiftUI

/// A tab's SwiftUI content can have valid frames before UIKit can present a cover from it.
struct TourPresenterReadiness: UIViewControllerRepresentable {
    @Binding var isReady: Bool

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.setReady = { isReady = $0 }
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        var setReady: ((Bool) -> Void)?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            setReady?(true)
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            setReady?(false)
        }
    }
}

struct ConversationTourView: View {
    let languageFrame: CGRect
    let microphoneFrame: CGRect
    let contentBottom: CGFloat
    var isInitialTour = false
    let finish: (Bool) -> Void
    @EnvironmentObject private var analytics: ProductAnalytics

    private enum Step {
        case languages, tabs, microphone

        var caption: String {
            switch self {
            case .languages: "Choose your languages. Tap the arrows to switch sides or the phone icon at top left to connect two iPhones."
            case .tabs: "Use Side by Side when you both read from the same side of the phone. Use Face to Face across a table. Find saved conversations in History."
            case .microphone: "Tap the mic once and take turns. Speak Duet translates when you pause."
            }
        }
    }

    @State private var step = Step.languages
    @AccessibilityFocusState private var captionFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            let bounds = proxy.frame(in: .global)
            let target = targetRect(in: bounds)
            let below = target.midY < bounds.height / 2
            let room = below ? bounds.height - target.maxY : target.minY
            ZStack {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: bounds.size))
                    path.addRoundedRect(in: target, cornerSize: CGSize(width: 24, height: 24))
                }
                .fill(.black.opacity(0.62), style: FillStyle(eoFill: true))
                .accessibilityHidden(true)

                VStack(spacing: 4) {
                    if below { arrow.rotationEffect(.degrees(180)) }
                    ViewThatFits(in: .vertical) {
                        callout.fixedSize(horizontal: false, vertical: true)
                        ScrollView { callout }
                    }
                    if !below { arrow }
                }
                .id(step)
                .transition(.identity)
                .padding(.horizontal, 20)
                .frame(maxWidth: 390)
                .frame(height: max(1, room - 12), alignment: below ? .top : .bottom)
                .position(x: bounds.width / 2, y: below ? target.maxY + room / 2 : room / 2)

                if step == .microphone {
                    Button { complete(startConversation: true) } label: {
                        Color.clear.contentShape(Rectangle())
                    }
                    .frame(width: target.width, height: target.height)
                    .position(x: target.midX, y: target.midY)
                    .accessibilityLabel("Start conversation")
                    .accessibilityIdentifier("tour.microphone")
                }
            }
        }
        .transaction { transaction in
            transaction.disablesAnimations = true
            transaction.animation = nil
        }
        .ignoresSafeArea()
        .countedScreen(.tour)
        .onAppear {
            analytics.record(.tourStarted)
            captionFocused = true
        }
        .onChange(of: step) { captionFocused = true }
        .accessibilityAction(.escape) { skip() }
    }

    private func complete(startConversation: Bool) {
        if isInitialTour { analytics.basic?.record(.tourComplete) }
        analytics.record(.tourCompleted)
        finish(startConversation)
    }

    private func skip() {
        analytics.record(.tourSkipped)
        finish(false)
    }

    private func targetRect(in bounds: CGRect) -> CGRect {
        if step == .tabs {
            // The system tab bar sits below the conversation's safe-area content.
            let top = min(max(contentBottom - bounds.minY, bounds.height * 0.72), bounds.height - 54)
            return CGRect(x: 10, y: top, width: bounds.width - 20, height: bounds.height - top - 4)
        }
        let frame = step == .languages ? languageFrame : microphoneFrame
        return frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY).insetBy(dx: -4, dy: -4)
    }

    private var arrow: some View {
        Path { path in
            path.move(to: CGPoint(x: 5, y: 2))
            path.addQuadCurve(to: CGPoint(x: 43, y: 15), control: CGPoint(x: 34, y: -2))
            path.addCurve(to: CGPoint(x: 31, y: 17), control1: CGPoint(x: 53, y: 33), control2: CGPoint(x: 21, y: 29))
            path.addQuadCurve(to: CGPoint(x: 27, y: 47), control: CGPoint(x: 56, y: 7))
            path.addLines([CGPoint(x: 29, y: 37), CGPoint(x: 27, y: 47), CGPoint(x: 37, y: 43)])
        }
        .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        .frame(width: 54, height: 50)
        .accessibilityHidden(true)
    }

    private var callout: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(step.caption)
                .font(.headline)
                .foregroundStyle(TranslatorTheme.ink)
                .accessibilityFocused($captionFocused)
            HStack {
                Button("Skip tour") { skip() }
                    .accessibilityIdentifier("tour.skip")
                Spacer()
                Button {
                    switch step {
                    case .languages: step = .tabs
                    case .tabs: step = .microphone
                    case .microphone: complete(startConversation: false)
                    }
                } label: {
                    Text(step == .microphone ? "Got it" : "Next")
                        .font(.headline)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 44)
                        .foregroundStyle(TranslatorTheme.onAccent)
                        .background(TranslatorTheme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tour.next")
            }
        }
        .padding(18)
        .background(TranslatorTheme.card, in: RoundedRectangle(cornerRadius: 20))
        .tint(TranslatorTheme.accent)
    }
}
