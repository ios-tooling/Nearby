import Foundation
import NearbyCore

public final class NearbySession: NSObject, @unchecked Sendable {
    public let configuration: NearbyConfiguration

    /// Creates a fresh subscription. Read `isActive` and `peers` for current state.
    public func events() -> AsyncStream<NearbyEvent> { eventBroker.stream() }

    public var peers: [NearbyPeer] {
        lock.withLock { peerStore.values.sorted { ($0.displayName, $0.id.rawValue) < ($1.displayName, $1.id.rawValue) } }
    }

    public var isActive: Bool { lock.withLock { transport != nil } }

    public var automaticallyConnectsDiscoveredPeers: Bool {
        get { lock.withLock { autoConnect } }
        set { lock.withLock { autoConnect = newValue } }
    }
    public var automaticallyReconnectsKnownPeers: Bool {
        get { lock.withLock { autoReconnect } }
        set { lock.withLock { autoReconnect = newValue } }
    }

    typealias TransportFactory = @Sendable (
        NearbyConfiguration, String, String, @escaping @Sendable (NearbyNetworkEvent) -> Void
    ) throws -> any NearbyTransport

    /// Mutable link state and the collections below are all protected by the session lock.
    private final class Link {
        let connection: any NearbyConnection
        let outbound: Bool
        var peerID: NearbyPeer.ID?
        var ready = false
        var established = false
        var deadline: Task<Void, Never>?
        var ping: Task<Void, Never>?
        var timeoutID = UUID()

        init(_ connection: any NearbyConnection, expectedPeerID: NearbyPeer.ID?) {
            self.connection = connection
            outbound = expectedPeerID != nil
            peerID = expectedPeerID
        }

        func cancel() {
            deadline?.cancel()
            ping?.cancel()
            connection.cancel()
        }
    }

    private let lock = NSRecursiveLock()
    private let eventBroker = NearbyEventBroker()
    private let registry = NearbyMessageRegistry()
    private let localID: String
    private let makeTransport: TransportFactory
    private var generation: UUID?
    private var transport: (any NearbyTransport)?
    private var links: [UUID: Link] = [:]
    private var linkByPeer: [NearbyPeer.ID: UUID] = [:]
    private var peerStore: [NearbyPeer.ID: NearbyPeer] = [:]
    private var discoveredRoles: [NearbyPeer.ID: NearbyConfiguration.Role] = [:]
    private var retries: [NearbyPeer.ID: Task<Void, Never>] = [:]
    private var retryDelays: [NearbyPeer.ID: Int] = [:]
    private var discoveryInfo: [String: String]
    private var localHello = Data()
    private var provisionFrame: Data?
    private var autoConnect: Bool
    private var autoReconnect: Bool

    public convenience init(configuration: NearbyConfiguration = .default) {
        self.init(configuration: configuration, localID: NearbyIdentity.localID())
    }

    convenience init(configuration: NearbyConfiguration, localID: String) {
        self.init(configuration: configuration, localID: localID) { configuration, serviceType, localID, callback in
            try NearbyNetworkTransport(configuration: configuration, serviceType: serviceType, localID: localID, onEvent: callback)
        }
    }

    init(configuration: NearbyConfiguration, localID: String, makeTransport: @escaping TransportFactory) {
        self.configuration = configuration
        self.localID = localID
        self.makeTransport = makeTransport
        discoveryInfo = configuration.discoveryInfo
        autoConnect = configuration.automaticallyConnectsDiscoveredPeers
        autoReconnect = configuration.automaticallyReconnectsKnownPeers
        super.init()
        registry.register(PingMessage.self)
        registry.register(ProvisionMessage.self)
    }

    deinit {
        transport?.stop()
        links.values.forEach { $0.cancel() }
        retries.values.forEach { $0.cancel() }
        eventBroker.finish()
    }

    public func register<Message: NearbyMessage>(_ type: Message.Type) {
        lock.withLock { registry.register(type) }
    }

    public func start() async throws {
        try start(serviceType: configuration.resolvedServiceType())
    }

    func start(serviceType: String) throws {
        try lock.withLock {
            guard transport == nil else { return }
            let generation = UUID()
            let hello = try NearbyHello(id: localID, configuration: configuration, discoveryInfo: discoveryInfo).encoded()
            let transport = try makeTransport(configuration, serviceType, localID) { [weak self] event in
                self?.handle(event, generation: generation)
            }
            self.transport = transport
            self.generation = generation
            localHello = hello
            do {
                try transport.start(discoveryInfo: discoveryInfo)
                eventBroker.emit(.started)
            } catch {
                self.generation = nil
                self.transport = nil
                transport.stop()
                throw error
            }
        }
    }

    public func stop() async {
        lock.withLock { stopTransport() }
    }

    private func stopTransport() {
        guard let transport else { return }
        generation = nil
        self.transport = nil
        transport.stop()
        let oldLinks = links
        links.removeAll()
        linkByPeer.removeAll()
        oldLinks.values.forEach { $0.cancel() }
        retries.values.forEach { $0.cancel() }
        retries.removeAll()
        retryDelays.removeAll()
        discoveredRoles.removeAll()
        for peer in NearbyPeerLifecycle.markAllKnownPeersOffline(&peerStore, at: .now) {
            eventBroker.emit(.peerLost(peer))
        }
        eventBroker.emit(.stopped)
    }

    public func updateDiscoveryInfo(_ info: [String: String]) async throws {
        try lock.withLock {
            if let transport {
                let hello = try NearbyHello(id: localID, configuration: configuration, discoveryInfo: info).encoded()
                try transport.updateDiscoveryInfo(info)
                localHello = hello
            }
            discoveryInfo = info
        }
    }

    public func updateProvisionedInfo(_ info: [String: JSONValue]) async {
        lock.withLock {
            do {
                let data = try Data(nearbyMessage: ProvisionMessage(info: info))
                guard data.count <= NearbyFrame.maximumPayload else {
                    throw NearbyError.failedToSendMessage("Provision data exceeds the frame size limit.")
                }
                provisionFrame = data
                for link in links.values where link.established { enqueue(data, on: link) }
            } catch {
                eventBroker.emit(.error(error as? NearbyError ?? .failedToSendMessage(error.localizedDescription)))
            }
        }
    }

    /// Starts a connection to a currently discovered peer. Observe events for acceptance or failure.
    public func connect(to peer: NearbyPeer) async throws {
        try lock.withLock {
            guard configuration.role != .advertiser, discoveredRoles[peer.id] != nil else {
                throw NearbyError.peerNotConnected(peer.id)
            }
            try dial(peer.id)
        }
    }

    public func send<Message: NearbyMessage>(_ message: Message, to peer: NearbyPeer) async throws {
        let connection = try lock.withLock {
            guard let id = linkByPeer[peer.id], let link = links[id], link.established else {
                throw NearbyError.peerNotConnected(peer.id)
            }
            return link.connection
        }
        try await send(Data(nearbyMessage: message), on: connection)
    }

    public func broadcast<Message: NearbyMessage>(_ message: Message) async throws {
        let connections = lock.withLock { links.values.filter(\.established).map(\.connection) }
        let data = try Data(nearbyMessage: message)
        for connection in connections { try await send(data, on: connection) }
    }

    private func send(_ data: Data, on connection: any NearbyConnection) async throws {
        do { try await connection.send(data) }
        catch let error as NearbyError { throw error }
        catch { throw NearbyError.failedToSendMessage(error.localizedDescription) }
    }

    private func handle(_ event: NearbyNetworkEvent, generation: UUID) {
        lock.withLock {
            guard self.generation == generation else {
                if case .incoming(let connection) = event { connection.cancel() }
                return
            }
            switch event {
            case let .found(rawID, name, info, role):
                guard rawID != localID, role != .browser else { return }
                let id = NearbyPeer.ID(rawValue: rawID)
                discoveredRoles[id] = role
                var peer = peerStore[id] ?? NearbyPeer(id: id, displayName: name)
                peer.displayName = name
                peer.discoveryInfo = info
                peer.state = NearbyPeerLifecycle.discoveryState(existingPeer: peer, activeSessionExists: linkByPeer[id] != nil)
                peerStore[id] = peer
                eventBroker.emit(.peerDiscovered(peer))
                if retries[id] == nil { automaticallyDial(id) }

            case .lost(let rawID):
                let id = NearbyPeer.ID(rawValue: rawID)
                discoveredRoles[id] = nil
                retries.removeValue(forKey: id)?.cancel()
                retryDelays[id] = nil
                guard var peer = peerStore[id] else { return }
                // A live socket survives disappearance of its Bonjour advertisement.
                if linkByPeer[id] == nil {
                    peer.state = .offline
                    peer.disconnectedAt = .now
                    peerStore[id] = peer
                }
                eventBroker.emit(.peerLost(peer))

            case .incoming(let connection):
                guard configuration.role != .browser, links.values.filter({ !$0.established && !$0.outbound }).count < 32 else {
                    connection.cancel()
                    return
                }
                track(connection, expectedPeerID: nil)

            case .error(let error):
                eventBroker.emit(.error(error))
            case .failed(let error):
                eventBroker.emit(.error(error))
                stopTransport()
            }
        }
    }

    private func shouldAutomaticallyDial(_ id: NearbyPeer.ID) -> Bool {
        guard let remoteRole = discoveredRoles[id], let peer = peerStore[id], linkByPeer[id] == nil,
              NearbyConnectionRole.shouldInitiate(localID: localID, role: configuration.role, remoteID: id.rawValue, remoteRole: remoteRole)
        else { return false }
        return peer.lastConnectedAt == nil ? autoConnect : autoReconnect
    }

    private func automaticallyDial(_ id: NearbyPeer.ID) {
        guard shouldAutomaticallyDial(id) else { return }
        do { try dial(id) }
        catch {
            eventBroker.emit(.error(error as? NearbyError ?? .connectionFailed(error.localizedDescription)))
            scheduleReconnect(id)
        }
    }

    private func dial(_ id: NearbyPeer.ID) throws {
        guard linkByPeer[id] == nil else { return }
        guard let transport, var peer = peerStore[id] else { throw NearbyError.peerNotConnected(id) }
        let connection = try transport.connect(to: id.rawValue)
        retries.removeValue(forKey: id)?.cancel()
        peer.state = .invited
        peerStore[id] = peer
        eventBroker.emit(.peerInvited(peer))
        track(connection, expectedPeerID: id)
    }

    private func track(_ connection: any NearbyConnection, expectedPeerID: NearbyPeer.ID?) {
        let link = Link(connection, expectedPeerID: expectedPeerID)
        let id = connection.id
        links[id] = link
        if let expectedPeerID { linkByPeer[expectedPeerID] = id }
        // Includes DNS resolution and TLS establishment, even if the remote never sends a byte.
        armDeadline(link, duration: .seconds(30))
        connection.start { [weak self] event in
            self?.lock.withLock { self?.handle(event, connectionID: id) }
        }
    }

    private func handle(_ event: NearbyConnectionEvent, connectionID: UUID) {
        guard let link = links[connectionID] else { return }
        switch event {
        case .ready:
            guard !link.ready else { return }
            link.ready = true
            if link.outbound, let id = link.peerID, var peer = peerStore[id] {
                peer.state = .connecting
                peerStore[id] = peer
                eventBroker.emit(.peerConnecting(peer))
                enqueue(localHello, on: link)
            }
        case .frame(let data):
            do {
                if link.established, let id = link.peerID {
                    try receive(data, from: id, on: link)
                } else {
                    try acceptHello(data, on: link)
                }
            } catch {
                eventBroker.emit(.error(error as? NearbyError ?? .malformedMessage(error.localizedDescription)))
                if !link.established { close(link) }
            }
        case .closed(let error):
            if let error { eventBroker.emit(.error(error as? NearbyError ?? .connectionFailed(error.localizedDescription))) }
            close(link)
        }
    }

    private func acceptHello(_ data: Data, on link: Link) throws {
        let hello = try NearbyHello.decode(data)
        let id = NearbyPeer.ID(rawValue: hello.id)
        guard link.ready, hello.id != localID,
              link.outbound ? hello.role != .browser && link.peerID == id : hello.role != .advertiser
        else { throw NearbyError.malformedMessage("Unexpected peer identity or connection role.") }

        var peer = peerStore[id] ?? NearbyPeer(id: id, displayName: hello.displayName)
        peer.displayName = hello.displayName
        peer.discoveryInfo = hello.discoveryInfo
        if !link.outbound {
            if let existingID = linkByPeer[id], let existing = links[existingID] {
                // Simultaneous manual dials pick the same surviving socket on both sides.
                guard existing.outbound, !existing.established,
                      !NearbyConnectionRole.shouldInitiate(localID: localID, role: configuration.role, remoteID: hello.id, remoteRole: hello.role)
                else { close(link); return }
                links.removeValue(forKey: existingID)?.cancel()
            }
            link.peerID = id
            linkByPeer[id] = link.connection.id
            peer.state = .connecting
            peerStore[id] = peer
            eventBroker.emit(.invitationReceived(from: peer))
            guard configuration.invitationPolicy == .automatic else { close(link); return }
            eventBroker.emit(.peerConnecting(peer))
            enqueue(localHello, on: link)
            guard links[link.connection.id] != nil else { return }
        }
        link.established = true
        link.deadline?.cancel()
        link.deadline = nil
        link.timeoutID = UUID()
        peer.state = .connected
        peer.lastConnectedAt = .now
        peer.disconnectedAt = nil
        peer.lastPingReceivedAt = nil
        peer.provisionedInfo = [:]
        peerStore[id] = peer
        retries.removeValue(forKey: id)?.cancel()
        retryDelays[id] = nil
        startPing(on: link)
        eventBroker.emit(.peerConnected(peer))
        if let provisionFrame { enqueue(provisionFrame, on: link) }
    }

    private func receive(_ data: Data, from id: NearbyPeer.ID, on link: Link) throws {
        guard var peer = peerStore[id] else { return }
        switch try registry.decode(data) {
        case let provision as ProvisionMessage:
            peer.provisionedInfo = provision.info
            peer.state = .provisioned
            peerStore[id] = peer
            eventBroker.emit(.peerUpdated(peer))
        case is PingMessage:
            peer.lastPingReceivedAt = .now
            peerStore[id] = peer
            if let timeout = configuration.pingPolicy?.timeout { armDeadline(link, duration: timeout) }
            eventBroker.emit(.pingReceived(from: peer))
        case let message:
            eventBroker.emit(.messageReceived(message, from: peer))
        }
    }

    private func enqueue(_ data: Data, on link: Link) {
        let id = link.connection.id
        link.connection.send(data) { [weak self] result in
            guard case .failure(let error) = result, let self else { return }
            lock.withLock {
                guard let current = links[id] else { return }
                eventBroker.emit(.error(error as? NearbyError ?? .failedToSendMessage(error.localizedDescription)))
                close(current)
            }
        }
    }

    private func startPing(on link: Link) {
        guard let policy = configuration.pingPolicy, let data = try? Data(nearbyMessage: PingMessage()) else { return }
        let id = link.connection.id
        link.ping = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: policy.interval) } catch { return }
                self?.lock.withLock {
                    if let self, let current = self.links[id] { self.enqueue(data, on: current) }
                }
            }
        }
        if let timeout = policy.timeout { armDeadline(link, duration: timeout) }
    }

    private func armDeadline(_ link: Link, duration: Duration) {
        link.deadline?.cancel()
        let token = UUID()
        let id = link.connection.id
        link.timeoutID = token
        link.deadline = Task { [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }
            guard let self else { return }
            lock.withLock {
                guard let current = links[id], current.timeoutID == token else { return }
                eventBroker.emit(.error(.connectionFailed(current.established ? "Ping timed out." : "Peer handshake timed out.")))
                close(current)
            }
        }
    }

    private func close(_ link: Link) {
        links[link.connection.id] = nil
        link.cancel()
        guard let id = link.peerID, linkByPeer[id] == link.connection.id, var peer = peerStore[id] else { return }
        linkByPeer[id] = nil
        NearbyPeerLifecycle.markDisconnected(&peer, at: .now)
        peerStore[id] = peer
        eventBroker.emit(.peerDisconnected(peer))
        scheduleReconnect(id)
    }

    private func scheduleReconnect(_ id: NearbyPeer.ID) {
        guard retries[id] == nil, shouldAutomaticallyDial(id),
              let generation else { return }
        let seconds = retryDelays[id] ?? 1
        retryDelays[id] = min(seconds * 2, 30)
        retries[id] = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self else { return }
            lock.withLock {
                guard !Task.isCancelled, self.generation == generation else { return }
                retries[id] = nil
                automaticallyDial(id)
            }
        }
    }
}
