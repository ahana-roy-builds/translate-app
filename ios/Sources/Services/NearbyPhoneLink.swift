import Foundation
import Network
import OSLog
import WiFiAware

enum PhoneRole: String, Codable, Sendable {
    case host, guest
    var partner: Self { self == .host ? .guest : .host }
}

struct PhoneTurn: Codable, Equatable, Sendable {
    let id: UUID
    let original: String
    let translation: String
}

/// Each live connection carries one conversation. Old History entries never enter this protocol.
enum PhoneMessage: Codable, Sendable, Equatable {
    case hello(role: PhoneRole, language: AppLanguage, session: UUID?)
    case accepted(UUID)
    case ready
    case listen(UUID)
    case claim(UUID, strength: UInt8)
    case grant(UUID, PhoneRole)
    case turn(PhoneTurn)
    case received(UUID)
    case finished(UUID)
    case pause
    case end
}

@MainActor
protocol PhoneLink: AnyObject {
    var connected: ((UInt64, String) -> Void)? { get set }
    var received: ((PhoneMessage) -> Void)? { get set }
    var lost: (() -> Void)? { get set }
    func join(_ endpoint: WAEndpoint)
    func start(role: PhoneRole, device: UInt64?)
    func send(_ message: PhoneMessage)
    func close()
}

/// Wi-Fi Aware authenticates the chosen peer. TCP preserves order, including control messages
/// immediately followed by a transcript. A single writer prevents concurrent sends interleaving.
@MainActor
final class NearbyPhoneLink: PhoneLink {
    static let service = "_speak-duet._tcp"
    static var available: Bool {
        #if PRIVATE_BETA || targetEnvironment(simulator)
        false
        #else
        WACapabilities.supportedFeatures.contains(.wifiAware)
        #endif
    }

    var connected: ((UInt64, String) -> Void)?
    var received: ((PhoneMessage) -> Void)?
    var lost: (() -> Void)?
    private var discovery: Task<Void, Never>?
    private var reader: Task<Void, Never>?
    private var writer: Task<Void, Never>?
    private var outgoing: AsyncStream<PhoneMessage>.Continuation?
    private var generation = UUID()
    private static let maximumBytes = 12 * TurnTextPolicy.maximumFinalUTF8Bytes + 1024
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "SpeakDuet", category: "PhoneLink")

    // The picker has already located and authorized this service. The paired-device
    // list may still be updating after the PIN, and a second browse loses that result.
    func join(_ endpoint: WAEndpoint) {
        close()
        Self.log.notice("Connecting to the Wi-Fi Aware endpoint selected in the picker")
        connect(to: endpoint, expecting: endpoint.device.id, run: generation)
    }

    func start(role: PhoneRole, device: UInt64?) {
        close()
        let run = generation
        discovery = Task { [weak self] in
            do {
                switch role {
                case .host:
                    guard let service = WAPublishableService.allServices[Self.service] else {
                        throw PipelineError.server("Missing Wi-Fi Aware service.")
                    }
                    // Wait for the first system pairing before publishing. A returning session
                    // advertises only to the previously authenticated device.
                    for try await devices in WAPairedDevice.allDevices {
                        let allowed: WAPublisherListener.Devices
                        if let device {
                            guard let partner = devices[device] else { continue }
                            allowed = .selected([partner])
                        } else {
                            guard !devices.isEmpty else { continue }
                            allowed = .allPairedDevices
                        }
                        let listener = try NetworkListener(for: .wifiAware(.connecting(to: service, from: allowed))) {
                            TCP().noDelay(true).keepalive(idleTimeInSeconds: 6, count: 3, intervalInSeconds: 2)
                        }
                        try await listener.run { [weak self] connection in
                            self?.attach(connection, expecting: device, run: run)
                        }
                        break
                    }
                case .guest:
                    // A remembered shortcut or automatic reconnect has only a device ID.
                    guard let device, let service = WASubscribableService.allServices[Self.service],
                          let partner = try await WAPairedDevice.allDevices.current()?[device] else {
                        throw PipelineError.server("Choose a nearby iPhone again.")
                    }
                    let browser = NetworkBrowser(for: .wifiAware(.connecting(to: .selected([partner]), from: service)))
                    let endpoint: WAEndpoint = try await browser.run { endpoints in
                        guard let endpoint = endpoints.first(where: { $0.device.id == device }) else { return .continue }
                        return .finish(endpoint)
                    }
                    self?.connect(to: endpoint, expecting: device, run: run)
                }
            } catch {
                self?.failed(run, stage: "discovery")
            }
        }
    }

    private func connect(to endpoint: WAEndpoint, expecting device: UInt64, run: UUID) {
        guard generation == run else { return }
        attach(NetworkConnection(to: endpoint) {
            TCP().noDelay(true).keepalive(idleTimeInSeconds: 6, count: 3, intervalInSeconds: 2)
        }, expecting: device, run: run)
    }

    private func attach(_ connection: NetworkConnection<TCP>, expecting device: UInt64?, run: UUID) {
        guard generation == run, reader == nil else { return }
        let (messages, output) = AsyncStream.makeStream(of: PhoneMessage.self, bufferingPolicy: .bufferingOldest(32))
        outgoing = output
        writer = Task { [weak self] in
            do {
                try await connection.send(Data("SD01".utf8))
                for await message in messages {
                    try Task.checkCancellation()
                    let bytes = try JSONEncoder().encode(message)
                    guard bytes.count <= Self.maximumBytes else { throw PipelineError.noSpeech }
                    var length = UInt32(bytes.count).bigEndian
                    var frame = withUnsafeBytes(of: &length) { Data($0) }
                    frame.append(bytes)
                    try await connection.send(frame, endOfStream: message == .end)
                    if message == .end { return }
                }
            } catch { self?.failed(run, stage: "send") }
        }
        reader = Task { [weak self] in
            do {
                let version = try await connection.receive(exactly: 4).content
                guard version == Data("SD01".utf8),
                      let remote = try await connection.currentPath?.wifiAware?.endpoint.device,
                      device == nil || device == remote.id else { throw PipelineError.noSpeech }
                guard self?.generation == run else { return }
                Self.log.notice("Wi-Fi Aware peer verified")
                self?.connected?(remote.id, remote.name ?? "Nearby iPhone")
                while !Task.isCancelled {
                    let header = try await connection.receive(exactly: 4).content
                    let size = header.reduce(0) { ($0 << 8) | Int($1) }
                    guard (1...Self.maximumBytes).contains(size) else { throw PipelineError.noSpeech }
                    let bytes = try await connection.receive(exactly: size).content
                    guard self?.generation == run else { return }
                    self?.received?(try JSONDecoder().decode(PhoneMessage.self, from: bytes))
                }
            } catch { self?.failed(run, stage: "receive") }
        }
    }

    func send(_ message: PhoneMessage) {
        guard let outgoing else { return }
        if case .dropped = outgoing.yield(message) { failed(generation, stage: "queue") }
        if message == .end {
            // Give the final frame a chance to drain when the UI closes immediately.
            outgoing.finish()
            writer = nil
        }
    }

    private func failed(_ run: UUID, stage: String) {
        guard generation == run else { return }
        Self.log.error("Phone connection failed during \(stage, privacy: .public)")
        close()
        lost?()
    }

    func close() {
        generation = UUID()
        outgoing?.finish()
        outgoing = nil
        reader?.cancel()
        reader = nil
        writer?.cancel()
        writer = nil
        discovery?.cancel()
        discovery = nil
    }
}
