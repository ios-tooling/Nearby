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
    private var configuredKey: Data?
    var tlsKey: Data? { lock.withLock { configuredKey } }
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

    var factory: NearbySession.TransportFactory {
        { configuration, _, _, callback in
            self.lock.withLock {
                self.callbacks.append(callback)
                self.configuredKey = configuration.sharedKey
            }
            return self
        }
    }

    func session(_ config: NearbyConfiguration) throws -> NearbySession {
        let session = NearbySession(configuration: config, localID: UUID().uuidString, makeTransport: factory)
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

    private struct Enrollment {
        let backend = NearbyPairingMemoryBackend()
        let namespace = UUID().uuidString
        let local: NearbyPairing
        let other: NearbyPairing
        let otherID: UUID

        init() throws {
            local = try NearbyPairing(storage: NearbyPairingStorage(namespace: namespace, backend: backend))
            other = try NearbyPairing(storage: NearbyPairingStorage(namespace: UUID().uuidString,
                                                                     backend: NearbyPairingMemoryBackend()))
            otherID = try other.localID()
            try enroll()
        }

        func enroll() throws {
            let invitation = try local.createInvitation(displayName: "Local")
            let response = try other.acceptInvitation(invitation, displayName: "Twin")
            _ = try local.confirmResponse(response)
        }

        func reopenLocal() throws -> NearbyPairing {
            try NearbyPairing(storage: NearbyPairingStorage(namespace: namespace, backend: backend))
        }

        func session(on network: TestTransport, role: NearbyConfiguration.Role) throws -> NearbySession {
            // A caller-supplied group key must never override the selected peer's enrollment.
            let config = NearbyConfiguration(pingPolicy: nil, role: role, sharedKey: Data(repeating: 42, count: 32))
            let session = try NearbySession(configuration: config, pairing: reopenLocal(), trustedPeerID: otherID,
                                            makeTransport: network.factory)
            try session.start(serviceType: "nearby")
            return session
        }
    }

    @Test func pairedSessionChecksBothHellosAndRefusesSameNameImpostor() async throws {
        let enrollment = try Enrollment()
        let pairedID = enrollment.otherID.uuidString
        let impostor = NearbyPeer(id: .init(rawValue: UUID().uuidString), displayName: "Twin")
        let browser = TestTransport()
        let outgoing = try enrollment.session(on: browser, role: .browser)
        #expect(outgoing.configuration.sharedKey == nil)
        #expect(try browser.tlsKey == enrollment.other.sessionKey(for: enrollment.local.localID()))
        browser.emit(.found(id: impostor.id.rawValue, displayName: "Twin", discoveryInfo: [:], role: .advertiser))
        #expect(browser.dials.isEmpty)
        #expect(outgoing.peers.isEmpty)
        await #expect(throws: NearbyError.peerNotConnected(impostor.id)) { try await outgoing.connect(to: impostor) }

        browser.emit(.found(id: pairedID, displayName: "Twin", discoveryInfo: [:], role: .advertiser))
        let dial = try #require(browser.dials.first)
        dial.emit(.ready)
        #expect(try NearbyHello.decode(#require(dial.sent.first)).id == enrollment.local.localID().uuidString)
        dial.emit(.frame(try hello(id: impostor.id.rawValue)))
        #expect(dial.isCancelled)
        #expect(outgoing.peers.first?.lastConnectedAt == nil)
        await outgoing.stop()

        let listener = TestTransport()
        let incoming = try enrollment.session(on: listener, role: .advertiser)
        let socket = TestConnection()
        listener.emit(.incoming(socket))
        socket.emit(.ready)
        socket.emit(.frame(try hello(role: .browser, id: impostor.id.rawValue)))
        socket.emit(.frame(try Data(nearbyMessage: ProvisionMessage(info: ["leak": .bool(true)]))))
        #expect(socket.isCancelled)
        #expect(socket.sent.isEmpty)
        #expect(incoming.peers.isEmpty)
        await incoming.stop()
    }

    @Test func trustedSessionReconnectsAndRevocationStopsTrafficAcrossControllers() async throws {
        let enrollment = try Enrollment()
        let net = TestTransport()
        let session = try enrollment.session(on: net, role: .browser)
        let peerID = enrollment.otherID.uuidString
        net.emit(.found(id: peerID, displayName: "Renamed", discoveryInfo: [:], role: .advertiser))
        #expect(session.peers.first?.displayName == "Twin")
        let first = try #require(net.dials.first)
        first.emit(.ready)
        first.emit(.frame(try hello(id: peerID)))
        net.emit(.found(id: peerID, displayName: "Forged", discoveryInfo: ["fake": "true"], role: .advertiser))
        #expect(session.peers.first?.displayName == "Twin")
        #expect(session.peers.first?.discoveryInfo == ["phase": "two"])
        let peer = try #require(session.peers.first)
        #expect(peer.state == .connected)
        try await session.send(Note(text: "before"), to: peer)
        first.emit(.closed(nil))
        let deadline = ContinuousClock.now + .seconds(4)
        while net.dials.count < 2 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let second = try #require(net.dials.last)
        try #require(second.id != first.id)
        second.emit(.ready)
        second.emit(.frame(try hello(id: peerID)))
        second.emit(.frame(try Data(nearbyMessage: ProvisionMessage(info: ["before": .bool(true)]))))
        #expect(session.peers.first?.state == .provisioned)
        let queued = net.emit
        let framesBefore = second.sent

        try enrollment.local.revoke(enrollment.otherID)
        #expect(!session.isActive)
        #expect(second.isCancelled)
        #expect(session.peers.first?.state == .offline)
        await #expect(throws: (any Error).self) { try await session.send(Note(text: "after"), to: peer) }
        await #expect(throws: (any Error).self) { try await session.broadcast(Note(text: "after")) }
        await session.updateProvisionedInfo(["after": .bool(true)])
        second.emit(.frame(try Data(nearbyMessage: ProvisionMessage(info: ["after": .bool(true)]))))
        let late = TestConnection()
        queued(.incoming(late))
        queued(.found(id: peerID, displayName: "Stale", discoveryInfo: [:], role: .advertiser))
        #expect(late.isCancelled)
        #expect(net.dials.count == 2)
        #expect(second.sent == framesBefore)
        #expect(session.peers.first?.provisionedInfo == ["before": .bool(true)])
        #expect(throws: (any Error).self) { try session.start(serviceType: "nearby") }
        #expect(throws: (any Error).self) { try enrollment.session(on: TestTransport(), role: .browser) }

        try enrollment.other.revoke(enrollment.local.localID())
        try enrollment.enroll()
        #expect(throws: (any Error).self) { try session.start(serviceType: "nearby") }
        let replacementNetwork = TestTransport()
        let replacement = try enrollment.session(on: replacementNetwork, role: .browser)
        #expect(replacementNetwork.tlsKey != net.tlsKey)
        #expect(replacement.isActive)
        await replacement.stop()
    }

    @Test func replacingPairingWhileConnectedRequiresNewSession() async throws {
        let enrollment = try Enrollment()
        let net = TestTransport()
        let session = try enrollment.session(on: net, role: .advertiser)
        let first = TestConnection()
        net.emit(.incoming(first))
        first.emit(.ready)
        first.emit(.frame(try hello(role: .browser, id: enrollment.otherID.uuidString)))
        try #require(session.peers.first?.state == .connected)

        try enrollment.enroll()
        #expect(!session.isActive)
        #expect(first.isCancelled)
        #expect(throws: (any Error).self) { try session.start(serviceType: "nearby") }
        let freshNetwork = TestTransport()
        let fresh = try enrollment.session(on: freshNetwork, role: .advertiser)
        #expect(freshNetwork.tlsKey != net.tlsKey)
        await fresh.stop()
    }

    private struct DecodeNotification: NearbyMessage {
        static let kind = "test.decode-notification"
        let name: String

        init(name: String) { self.name = name }

        init(from decoder: any Decoder) throws {
            name = try decoder.singleValueContainer().decode(String.self)
            NotificationCenter.default.post(name: .init(name), object: nil)
        }

        func encode(to encoder: any Encoder) throws {
            var value = encoder.singleValueContainer()
            try value.encode(name)
        }
    }

    @Test func revocationDuringCustomDecodingSuppressesMessageDelivery() async throws {
        let enrollment = try Enrollment()
        let net = TestTransport()
        var session: NearbySession? = try enrollment.session(on: net, role: .advertiser)
        session?.register(DecodeNotification.self)
        let socket = TestConnection()
        net.emit(.incoming(socket))
        socket.emit(.ready)
        socket.emit(.frame(try hello(role: .browser, id: enrollment.otherID.uuidString)))
        try #require(session?.peers.first?.state == .connected)
        let events = try #require(session?.events())

        let notificationName = UUID().uuidString
        let observer = NotificationCenter.default.addObserver(forName: .init(notificationName), object: nil, queue: nil) { _ in
            let revoked = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                defer { revoked.signal() }
                do { try enrollment.local.revoke(enrollment.otherID) }
                catch { Issue.record("Revocation failed during decode") }
            }
            #expect(revoked.wait(timeout: .now() + 2) == .success)
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        socket.emit(.frame(try Data(nearbyMessage: DecodeNotification(name: notificationName))))
        #expect(socket.isCancelled)
        #expect(session?.isActive == false)
        session = nil
        for await event in events {
            if case .messageReceived = event { Issue.record("Delivered a message after revocation") }
        }
    }

    @Test(arguments: [true, false])
    func trustReadFailureClosesSessionBeforeSendingOrReceiving(sendFirst: Bool) async throws {
        let enrollment = try Enrollment()
        let net = TestTransport()
        let session = try enrollment.session(on: net, role: .advertiser)
        let socket = TestConnection()
        net.emit(.incoming(socket))
        socket.emit(.ready)
        socket.emit(.frame(try hello(role: .browser, id: enrollment.otherID.uuidString)))
        let peer = try #require(session.peers.first)
        try #require(peer.state == .connected)
        let sent = socket.sent

        // Simulate an unreadable record changed outside the process, without a notification.
        let oldRecord = try #require(enrollment.backend.load(namespace: enrollment.namespace))
        let damaged = NearbyPairingSnapshot(revision: Data(repeating: 0, count: 16), payload: Data())
        try #require(enrollment.backend.replace(namespace: enrollment.namespace, expected: oldRecord.revision, with: damaged))
        if sendFirst {
            await #expect(throws: (any Error).self) { try await session.send(Note(text: "blocked"), to: peer) }
        } else {
            socket.emit(.frame(try Data(nearbyMessage: ProvisionMessage(info: ["blocked": .bool(true)]))))
        }
        #expect(!session.isActive)
        #expect(socket.isCancelled)
        #expect(socket.sent == sent)
        #expect(session.peers.first?.provisionedInfo.isEmpty == true)
        #expect(throws: (any Error).self) { try session.start(serviceType: "nearby") }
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
