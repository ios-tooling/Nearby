import Foundation
import Testing
@testable import Nearby

/// Drives network callbacks explicitly, including callbacks a cancelled socket already queued.
private final class TestConnection: NearbyConnection, @unchecked Sendable {
    let id = UUID()
    private let lock = NSLock()
    private var callback: (@Sendable (NearbyConnectionEvent) -> Void)?
    private var frames: [Data] = []
    private var cancelled = false
    var sent: [Data] { lock.withLock { frames } }
    var isCancelled: Bool { lock.withLock { cancelled } }

    func start(onEvent: @escaping @Sendable (NearbyConnectionEvent) -> Void) {
        lock.withLock { callback = onEvent }
    }

    func emit(_ event: NearbyConnectionEvent) {
        lock.withLock { callback }?(event)
    }

    func cancel() { lock.withLock { cancelled = true } }

    func send(_ data: Data, completion: @escaping @Sendable (Result<Void, any Error>) -> Void) {
        lock.withLock { frames.append(data) }
        completion(.success(()))
    }
}

private final class TestTransport: NearbyTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var connections: [TestConnection] = []
    private var callbacks: [@Sendable (NearbyNetworkEvent) -> Void] = []
    var dials: [TestConnection] { lock.withLock { connections } }
    var emit: @Sendable (NearbyNetworkEvent) -> Void { lock.withLock { callbacks.last! } }

    func start(discoveryInfo: [String: String]) throws {}
    func stop() {}
    func updateDiscoveryInfo(_ info: [String: String]) throws {}
    func connect(to peerID: String) throws -> any NearbyConnection {
        let connection = TestConnection()
        lock.withLock { connections.append(connection) }
        return connection
    }

    func session(_ config: NearbyConfiguration) throws -> NearbySession {
        let session = NearbySession(configuration: config, localID: UUID().uuidString) { _, _, _, callback in
            self.lock.withLock { self.callbacks.append(callback) }
            return self
        }
        try session.start(serviceType: "nearby")
        return session
    }
}

struct NearbyTransportSessionTests {
    private struct Note: NearbyMessage {
        static let kind = "test.note"
        var text: String
    }

    private let remote = UUID().uuidString

    private func discover(_ transport: TestTransport) {
        transport.emit(.found(id: remote, displayName: "Twin", discoveryInfo: ["phase": "one"], role: .advertiser))
    }

    private func hello(role: NearbyConfiguration.Role = .advertiser, id: String? = nil) throws -> Data {
        let configuration = NearbyConfiguration(peerDisplayName: "Twin", role: role)
        return try NearbyHello(id: id ?? remote, configuration: configuration, discoveryInfo: ["phase": "two"]).encoded()
    }

    @Test func manualConnectionHandshakeAndTypedTraffic() async throws {
        let net = TestTransport()
        let config = NearbyConfiguration(peerDisplayName: "Twin", pingPolicy: nil,
                                         automaticallyConnectsDiscoveredPeers: false, role: .browser)
        let session = try net.session(config)
        session.register(Note.self)
        discover(net)
        let peer = try #require(session.peers.first)
        #expect(peer.discoveryInfo == ["phase": "one"])
        #expect(net.dials.isEmpty)
        try await session.connect(to: peer)
        let socket = try #require(net.dials.first)
        socket.emit(.ready)
        #expect(try NearbyHello.decode(#require(socket.sent.first)).role == .browser)
        await #expect(throws: NearbyError.peerNotConnected(peer.id)) { try await session.send(Note(text: "early"), to: peer) }

        socket.emit(.frame(try hello()))
        #expect(session.peers.first?.state == .connected)
        #expect(session.peers.first?.discoveryInfo == ["phase": "two"])
        await session.updateProvisionedInfo(["color": .string("red")])
        try await session.send(Note(text: "direct"), to: peer)
        try await session.broadcast(Note(text: "broadcast"))
        let registry = NearbyMessageRegistry()
        registry.register(ProvisionMessage.self)
        registry.register(Note.self)
        let sent = try socket.sent.dropFirst().map { try registry.decode($0) }
        #expect(sent[0] as? ProvisionMessage == ProvisionMessage(info: ["color": .string("red")]))
        #expect(sent.dropFirst().compactMap { $0 as? Note } == [Note(text: "direct"), Note(text: "broadcast")])

        var events = session.events().makeAsyncIterator()
        socket.emit(.frame(try Data(nearbyMessage: Note(text: "reply"))))
        guard case let .messageReceived(message, from: sender)? = await events.next() else {
            Issue.record("Expected a registered message"); return
        }
        #expect(message as? Note == Note(text: "reply"))
        #expect(sender.id == peer.id)
        socket.emit(.frame(try Data(nearbyMessage: ProvisionMessage(info: ["ready": .bool(true)]))))
        socket.emit(.frame(try Data(nearbyMessage: PingMessage())))
        #expect(session.peers.first?.state == .provisioned)
        #expect(session.peers.first?.provisionedInfo == ["ready": .bool(true)])
        #expect(session.peers.first?.lastPingReceivedAt != nil)
        net.emit(.lost(id: remote))
        #expect(session.peers.first?.state == .provisioned)
        await session.stop()
        #expect(socket.isCancelled)
        #expect(session.peers.first?.state == .offline)
    }

    @Test func firstDialRetriesWhileAdvertisedAndChecksExpectedIdentity() async throws {
        let net = TestTransport()
        let session = try net.session(NearbyConfiguration(pingPolicy: nil, role: .browser))
        discover(net)
        let first = try #require(net.dials.first)
        first.emit(.ready)
        first.emit(.frame(try hello(id: UUID().uuidString)))
        #expect(first.isCancelled)
        #expect(session.peers.first?.state == .disconnected)
        let deadline = ContinuousClock.now + .seconds(4)
        while net.dials.count < 2 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let second = try #require(net.dials.last)
        #expect(second.id != first.id)
        second.emit(.ready)
        second.emit(.frame(try hello()))
        first.emit(.closed(nil))
        #expect(session.peers.first?.state == .connected)

        session.automaticallyReconnectsKnownPeers = false
        second.emit(.closed(nil))
        discover(net)
        #expect(net.dials.count == 2)
        await session.stop()
    }

    @Test func reconnectsAnEstablishedPeerWithoutAnotherDiscoveryEvent() async throws {
        let net = TestTransport()
        let session = try net.session(NearbyConfiguration(pingPolicy: nil, role: .browser))
        discover(net)
        let first = try #require(net.dials.first)
        first.emit(.ready)
        first.emit(.frame(try hello()))
        session.automaticallyConnectsDiscoveredPeers = false
        first.emit(.closed(nil))
        let deadline = ContinuousClock.now + .seconds(4)
        while net.dials.count < 2 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(net.dials.count == 2)
        #expect(session.peers.first?.state == .invited)
        await session.stop()
    }

    @Test func pendingInvitationsAndHelloSizeAreBounded() async throws {
        let net = TestTransport()
        let session = try net.session(NearbyConfiguration(pingPolicy: nil, role: .advertiser))
        let sockets = (0..<33).map { _ in TestConnection() }
        for socket in sockets { net.emit(.incoming(socket)) }
        #expect(sockets.filter(\.isCancelled).count == 1)

        sockets[0].emit(.ready)
        // Valid JSON padded beyond the hello size limit.
        var oversized = try hello(role: .browser)
        oversized.append(Data(repeating: 32, count: 16 * 1024))
        sockets[0].emit(.frame(oversized))
        #expect(sockets[0].isCancelled)
        #expect(session.peers.isEmpty)
        let replacement = TestConnection()
        net.emit(.incoming(replacement))
        replacement.emit(.ready)
        replacement.emit(.frame(try hello(role: .browser)))
        #expect(session.peers.first?.state == .connected)
        await session.stop()
    }

    @Test func rejectsInvitationBeforeExposingConnection() throws {
        let net = TestTransport()
        let session = try net.session(NearbyConfiguration(invitationPolicy: .rejectAll, pingPolicy: nil, role: .advertiser))
        let socket = TestConnection()
        net.emit(.incoming(socket))
        socket.emit(.ready)
        socket.emit(.frame(try hello(role: .browser)))
        #expect(socket.sent.isEmpty)
        #expect(socket.isCancelled)
        #expect(session.peers.first?.lastConnectedAt == nil)
        #expect(session.peers.first?.state == .disconnected)
    }

    @Test func acceptedInboundHelloPrecedesProvisionAndPingTimeoutClosesSocket() async throws {
        let net = TestTransport()
        let session = try net.session(NearbyConfiguration(pingPolicy: .init(interval: .milliseconds(20), timeout: .milliseconds(200)), role: .advertiser))
        await session.updateProvisionedInfo(["ready": .bool(true)])
        let socket = TestConnection()
        net.emit(.incoming(socket))
        socket.emit(.ready)
        socket.emit(.frame(try hello(role: .browser)))
        #expect(try NearbyHello.decode(socket.sent[0]).role == .advertiser)
        #expect(try NearbyMessageEnvelope.decode(from: socket.sent[1]).kind == ProvisionMessage.kind)
        #expect(session.peers.first?.state == .connected)

        let deadline = ContinuousClock.now + .seconds(3)
        while !socket.isCancelled && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(socket.isCancelled)
        #expect(session.peers.first?.state == .disconnected)
        #expect(try socket.sent.dropFirst(2).contains { try NearbyMessageEnvelope.decode(from: $0).kind == PingMessage.kind })
    }

    @Test func failedGenerationIgnoresQueuedEventsAfterRestart() throws {
        let net = TestTransport()
        let session = try net.session(NearbyConfiguration(pingPolicy: nil, role: .browser))
        let old = net.emit
        discover(net)
        let first = try #require(net.dials.first)
        old(.error(.failedToStartBrowsing("waiting")))
        #expect(session.isActive)
        old(.failed(.failedToStartBrowsing("failed")))
        #expect(!session.isActive)
        #expect(first.isCancelled)
        #expect(session.peers.first?.state == .offline)

        try session.start(serviceType: "nearby")
        let late = TestConnection()
        old(.incoming(late))
        old(.found(id: UUID().uuidString, displayName: "Stale", discoveryInfo: [:], role: .advertiser))
        old(.failed(.failedToStartBrowsing("stale")))
        first.emit(.ready)
        #expect(late.isCancelled)
        #expect(session.isActive)
        #expect(session.peers.count == 1)
        #expect(session.peers.first?.state == .offline)
    }
}
