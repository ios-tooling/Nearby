import Nearby
import Observation
import SwiftUI

@MainActor
@Observable
public final class NearbyModel {
    public private(set) var isActive = false
    public private(set) var peers: [NearbyPeer] = []
    public private(set) var log: [NearbyLogEntry] = []
    public var automaticallyConnectsDiscoveredPeers: Bool {
        didSet {
            session.automaticallyConnectsDiscoveredPeers = automaticallyConnectsDiscoveredPeers
        }
    }
    public var automaticallyReconnectsKnownPeers: Bool {
        didSet {
            session.automaticallyReconnectsKnownPeers = automaticallyReconnectsKnownPeers
        }
    }

    private let session: NearbySession
    @ObservationIgnored private nonisolated(unsafe) var eventTask: Task<Void, Never>?

    public init(session: NearbySession) {
        self.session = session
        self.isActive = session.isActive
        self.peers = session.peers
        self.automaticallyConnectsDiscoveredPeers = session.automaticallyConnectsDiscoveredPeers
        self.automaticallyReconnectsKnownPeers = session.automaticallyReconnectsKnownPeers
        if session.isActive {
            log.append(NearbyLogEntry(message: "Session already active"))
        }
        startObserving()
    }

    deinit {
        eventTask?.cancel()
    }

    public func start() async throws {
        try await session.start()
        isActive = session.isActive
        peers = session.peers
    }

    public func stop() async {
        await session.stop()
        isActive = session.isActive
        peers = session.peers
    }

    public func register<Message: NearbyMessage>(_ type: Message.Type) {
        session.register(type)
    }

    public func updateDiscoveryInfo(_ discoveryInfo: [String: String]) async throws {
        try await session.updateDiscoveryInfo(discoveryInfo)
    }

    public func updateProvisionedInfo(_ info: [String: JSONValue]) async {
        await session.updateProvisionedInfo(info)
    }

    public func send<Message: NearbyMessage>(_ message: Message, to peer: NearbyPeer) async throws {
        try await session.send(message, to: peer)
    }

    public func connect(to peer: NearbyPeer) async throws {
        try await session.connect(to: peer)
    }

    public func broadcast<Message: NearbyMessage>(_ message: Message) async throws {
        try await session.broadcast(message)
    }

    private func startObserving() {
        eventTask?.cancel()
        let stream = session.events()
        eventTask = Task { @MainActor [weak self] in
            for await event in stream {
                self?.apply(event)
            }
        }
    }

    private func apply(_ event: NearbyEvent) {
        switch event {
        case .started:
            isActive = true
            appendLog("Session started")

        case .stopped:
            isActive = false
            appendLog("Session stopped")

        case .peerDiscovered(let peer):
            upsert(peer)
            appendLog("Discovered \(peer.displayName)")

        case .peerLost(let peer):
            upsert(peer)
            appendLog("Lost \(peer.displayName)")

        case .peerInvited(let peer):
            upsert(peer)
            appendLog("Invited \(peer.displayName)")

        case .invitationReceived(let peer):
            upsert(peer)
            appendLog("Invitation from \(peer.displayName)")

        case .peerConnecting(let peer):
            upsert(peer)
            appendLog("Connecting \(peer.displayName)")

        case .peerConnected(let peer):
            upsert(peer)
            appendLog("Connected \(peer.displayName)")

        case .peerDisconnected(let peer):
            upsert(peer)
            appendLog("Disconnected \(peer.displayName)")

        case .peerUpdated(let peer):
            upsert(peer)

        case .messageReceived(let message, let peer):
            upsert(peer)
            appendLog("Received \(type(of: message).kind) from \(peer.displayName)")

        case .pingReceived(let peer):
            upsert(peer)

        case .error(let error):
            appendLog(error.localizedDescription, level: .error)
        }
    }

    private func upsert(_ peer: NearbyPeer) {
        if let index = peers.firstIndex(where: { $0.id == peer.id }) {
            peers[index] = peer
        } else {
            peers.append(peer)
        }

        peers.sort { $0.displayName < $1.displayName }
    }

    private func appendLog(_ message: String, level: NearbyLogEntry.Level = .info) {
        log.append(NearbyLogEntry(level: level, message: message))
        if log.count > 500 {
            log.removeFirst(log.count - 500)
        }
    }
}
