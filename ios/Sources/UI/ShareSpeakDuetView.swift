import CoreImage.CIFilterBuiltins
import SwiftUI

struct ShareSpeakDuetMenuItem: View {
    var body: some View {
        if ShareSpeakDuetView.appStoreURL != nil {
            NavigationLink(value: TalkDestination.shareApp) {
                Label("Share Speak Duet", systemImage: "square.and.arrow.up")
            }
        }
    }
}

struct ShareSpeakDuetView: View {
    static var appStoreURL: URL? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "SPEAK_DUET_APP_STORE_ID") as? String,
              !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return URL(string: "https://apps.apple.com/app/id\(id)")
    }

    var body: some View {
        ScrollView {
            if let url = Self.appStoreURL {
                VStack(spacing: 24) {
                    if let image = Self.qrCode(for: url) {
                        Text("Scan to open Speak Duet in the App Store.")
                            .multilineTextAlignment(.center)
                        Image(image, scale: 1, label: Text("Speak Duet App Store QR code"))
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 224, height: 224)
                            .padding(32)
                            .background(.white, in: RoundedRectangle(cornerRadius: 16))
                            .accessibilityIdentifier("shareApp.qrCode")
                    }

                    ShareLink(item: url) {
                        Label("Share App Store link", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("shareApp.link")
                }
                .padding(24)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Share Speak Duet")
        .countedScreen(.share)
        .navigationBarTitleDisplayMode(.inline)
    }

    static func qrCode(for url: URL) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}
