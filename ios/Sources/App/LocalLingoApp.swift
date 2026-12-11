import FirebaseCore
import SwiftUI

final class SpeakDuetAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        if FirebaseApp.app() == nil,
           let path = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
           let options = FirebaseOptions(contentsOfFile: path),
           options.bundleID == Bundle.main.bundleIdentifier {
            FirebaseApp.configure()
        }
        return true
    }
}

@main
struct LocalLingoApp: App {
    @UIApplicationDelegateAdaptor(SpeakDuetAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            // Hosted unit tests configure StoreKit before its first use in this process.
            if NSClassFromString("XCTestCase") != nil && !ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests") {
                Color.clear
            } else {
                SpeakDuetRoot()
            }
            #else
            SpeakDuetRoot()
            #endif
        }
    }
}

private struct SpeakDuetRoot: View {
    @StateObject private var container = AppContainer()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            RootView(container: container)
                .onOpenURL { _ = container.authentication.handleURL($0) }
            if scenePhase != .active { PrivacyCover().transition(.opacity) }
            PrivacyShieldHost(isPresented: scenePhase != .active).frame(width: 0, height: 0)
        }
        .onChange(of: scenePhase) { _, phase in
            let isActive = phase == .active
            container.conversation.handleSceneActivity(isActive: isActive)
            if isActive {
                container.access.refresh()
                Task {
                    container.languagePacks.invalidateCatalog()
                    await container.languagePacks.check(container.continuousConversation.displayedPair)
                }
            }
            if isActive, container.capabilities.subscriptionsEnabled {
                Task { await container.subscription.refresh() }
            }
        }
    }
}

struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(TranslatorTheme.accent)
                Text("Speak Duet").font(.title2.bold())
                Text("Conversation hidden for privacy").font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
