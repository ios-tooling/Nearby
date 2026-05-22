import Foundation
import MultipeerConnectivity
import NearbyCore
import os

public final class NearbySession: NSObject, @unchecked Sendable {
    public static let shared = NearbySession()

    public let configuration: NearbyConfiguration
    public var events: AsyncStream<NearbyEvent> { eventBroker.stream() }
    public var peers: [NearbyPeer] {
        lock.withLock { peerStore.values.sorted { $0.displayName < $1.displayName } }
    }
    public var automaticallyConnectsDiscoveredPeers: Bool {
        get { lock.withLock { _automaticallyConnectsDiscoveredPeers } }
        set { lock.withLock { _automaticallyConnectsDiscoveredPeers = newValue } }
    }
    public var automaticallyReconnectsKnownPeers: Bool {
        get { lock.withLock { _automaticallyReconnectsKnownPeers } }
        set { lock.withLock { _automaticallyReconnectsKnownPeers = newValue } }
    }

    public private(set) var isActive = false

    private let lock = NSRecursiveLock()
    private let eventBroker = NearbyEventBroker()
    private let logger: Logger
    private let localPeerID: MCPeerID

    private var serviceType: String?
    private var browser: MCNearbyServiceBrowser?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var sessions: [NearbyPeer.ID: MCSession] = [:]
    private var peerIDs: [NearbyPeer.ID: MCPeerID] = [:]
    private var peerStore: [NearbyPeer.ID: NearbyPeer] = [:]
    private var pingTasks: [NearbyPeer.ID: Task<Void, Never>] = [:]
    private var timeoutTasks: [NearbyPeer.ID: Task<Void, Never>] = [:]
    private var registry = NearbyMessageRegistry()
    private var localProvisionedInfo: [String: JSONValue] = [:]
    private var currentDiscoveryInfo: [String: String]
    private var _automaticallyConnectsDiscoveredPeers: Bool
    private var _automaticallyReconnectsKnownPeers: Bool

    public init(configuration: NearbyConfiguration = .default) {
        self.configuration = configuration
        self.localPeerID = MCPeerID.nearbyLocalPeerID(displayName: configuration.peerDisplayName)
        self.logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Nearby", category: "Nearby")
        self.currentDiscoveryInfo = configuration.discoveryInfo
        self._automaticallyConnectsDiscoveredPeers = configuration.automaticallyConnectsDiscoveredPeers
        self._automaticallyReconnectsKnownPeers = configuration.automaticallyReconnectsKnownPeers
        super.init()

        registry.register(PingMessage.self)
        registry.register(ProvisionMessage.self)
    }

    deinit {
        eventBroker.finish()
    }

    public func register<Message: NearbyMessage>(_ type: Message.Type) {
        lock.withLock {
            registry.register(type)
        }
    }

    public func start() async throws {
        let resolvedServiceType = try configuration.resolvedServiceType()

        let startState = lock.withLock {
            if isActive { return false }
            serviceType = resolvedServiceType
            return true
        }

        guard startState else { return }
        let discoveryInfo = lock.withLock { currentDiscoveryInfo }

        let browser = MCNearbyServiceBrowser(peer: localPeerID, serviceType: resolvedServiceType)
        let advertiser = MCNearbyServiceAdvertiser(
            peer: localPeerID,
            discoveryInfo: discoveryInfo,
            serviceType: resolvedServiceType
        )

        browser.delegate = self
        advertiser.delegate = self

        lock.withLock {
            self.browser = browser
            self.advertiser = advertiser
            self.isActive = true
        }

        browser.startBrowsingForPeers()
        advertiser.startAdvertisingPeer()
        logger.info("Nearby session started with service type \(resolvedServiceType, privacy: .public)")
        eventBroker.emit(.started)
    }

    public func stop() async {
        let state = lock.withLock {
            let browser = self.browser
            let advertiser = self.advertiser
            let sessions = Array(self.sessions.values)
            let pingTasks = Array(self.pingTasks.values)
            let timeoutTasks = Array(self.timeoutTasks.values)
            let offlinePeers = self.markAllKnownPeersOffline()

            self.browser = nil
            self.advertiser = nil
            self.sessions = [:]
            self.peerIDs = [:]
            self.pingTasks = [:]
            self.timeoutTasks = [:]
            self.isActive = false

            return (browser, advertiser, sessions, pingTasks, timeoutTasks, offlinePeers)
        }

        state.0?.stopBrowsingForPeers()
        state.1?.stopAdvertisingPeer()
        state.2.forEach { $0.disconnect() }
        state.3.forEach { $0.cancel() }
        state.4.forEach { $0.cancel() }
        state.5.forEach { eventBroker.emit(.peerLost($0)) }

        eventBroker.emit(.stopped)
        logger.info("Nearby session stopped")
    }

    public func updateDiscoveryInfo(_ discoveryInfo: [String: String]) async throws {
        let advertiserState = lock.withLock {
            currentDiscoveryInfo = discoveryInfo
            return (isActive, serviceType)
        }

        guard advertiserState.0 else { return }
        let resolvedServiceType = try advertiserState.1 ?? configuration.resolvedServiceType()

        let advertiser = MCNearbyServiceAdvertiser(
            peer: localPeerID,
            discoveryInfo: discoveryInfo,
            serviceType: resolvedServiceType
        )
        advertiser.delegate = self

        let oldAdvertiser = lock.withLock {
            let oldAdvertiser = self.advertiser
            self.advertiser = advertiser
            return oldAdvertiser
        }

        oldAdvertiser?.stopAdvertisingPeer()
        advertiser.startAdvertisingPeer()
    }

    public func updateProvisionedInfo(_ info: [String: JSONValue]) async {
        let connectedPeers = lock.withLock {
            localProvisionedInfo = info
            return peerStore.values.filter { $0.state.isConnected }
        }

        for peer in connectedPeers {
            try? await send(ProvisionMessage(info: info), to: peer)
        }
    }

    public func send<Message: NearbyMessage>(_ message: Message, to peer: NearbyPeer) async throws {
        try await send(message, to: peer.id)
    }

    public func broadcast<Message: NearbyMessage>(_ message: Message) async throws {
        let connectedPeerIDs = lock.withLock {
            peerStore.values
                .filter { $0.state.isConnected }
                .map(\.id)
        }

        for peerID in connectedPeerIDs {
            try await send(message, to: peerID)
        }
    }

    private func send<Message: NearbyMessage>(_ message: Message, to peerID: NearbyPeer.ID) async throws {
        let session = lock.withLock { sessions[peerID] }
        guard let session else { throw NearbyError.peerNotConnected(peerID) }

        do {
            let data = try Data(nearbyMessage: message)
            let transportPeerID = try lock.withLock {
                guard let peerID = peerIDs[peerID] else { throw NearbyError.peerNotConnected(peerID) }
                return peerID
            }
            try session.send(data, toPeers: [transportPeerID], with: .reliable)
        } catch let error as NearbyError {
            throw error
        } catch {
            throw NearbyError.failedToSendMessage(error.localizedDescription)
        }
    }

    private func session(for peerID: MCPeerID) -> MCSession {
        let id = peerID.nearbyID

        return lock.withLock {
            if let session = sessions[id] { return session }

            let session = MCSession(peer: localPeerID, securityIdentity: nil, encryptionPreference: .optional)
            session.delegate = self
            sessions[id] = session
            peerIDs[id] = peerID
            return session
        }
    }

    private func shouldInvite(_ peerID: MCPeerID) -> Bool {
        NearbyConnectionRole.shouldInvite(
            localDisplayName: localPeerID.displayName,
            remoteDisplayName: peerID.displayName
        )
    }

    private func peer(for peerID: MCPeerID) -> NearbyPeer? {
        lock.withLock {
            peerStore[peerID.nearbyID]
        }
    }

    private func hasSession(for peerID: MCPeerID) -> Bool {
        lock.withLock {
            sessions[peerID.nearbyID] != nil
        }
    }

    private func shouldAutomaticallyInvite(existingPeer: NearbyPeer?) -> Bool {
        lock.withLock {
            if existingPeer?.lastConnectedAt != nil {
                return _automaticallyReconnectsKnownPeers
            }

            return _automaticallyConnectsDiscoveredPeers
        }
    }

    private func discardSession(for peerID: NearbyPeer.ID) {
        lock.withLock {
            sessions[peerID] = nil
        }
    }

    private func upsertPeer(
        peerID: MCPeerID,
        discoveryInfo: [String: String]? = nil,
        state: NearbyPeer.State? = nil,
        update: ((inout NearbyPeer) -> Void)? = nil
    ) -> NearbyPeer {
        lock.withLock {
            let id = peerID.nearbyID
            var peer = peerStore[id] ?? NearbyPeer(
                id: id,
                displayName: peerID.displayName,
                discoveryInfo: discoveryInfo ?? [:],
                state: state ?? .unknown
            )

            if let discoveryInfo {
                peer.discoveryInfo = discoveryInfo
            }
            if let state {
                peer.state = state
            }
            update?(&peer)

            peerStore[id] = peer
            peerIDs[id] = peerID
            return peer
        }
    }

    private func stopPing(for peerID: NearbyPeer.ID) {
        lock.withLock {
            pingTasks[peerID]?.cancel()
            pingTasks[peerID] = nil
            timeoutTasks[peerID]?.cancel()
            timeoutTasks[peerID] = nil
        }
    }

    private func startPing(for peer: NearbyPeer) {
        guard let pingPolicy = configuration.pingPolicy else { return }

        stopPing(for: peer.id)

        let task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: pingPolicy.interval)
                guard !Task.isCancelled else { return }
                try? await self?.send(PingMessage(), to: peer.id)
            }
        }

        lock.withLock {
            pingTasks[peer.id] = task
        }
        scheduleTimeout(for: peer.id, timeout: pingPolicy.timeout)
    }

    private func scheduleTimeout(for peerID: NearbyPeer.ID, timeout: Duration?) {
        guard let timeout else { return }

        lock.withLock {
            timeoutTasks[peerID]?.cancel()
            timeoutTasks[peerID] = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled, let self else { return }
                let peer = self.disconnectTimedOutPeer(peerID)
                if let peer {
                    self.eventBroker.emit(.peerDisconnected(peer))
                }
            }
        }
    }

    private func disconnectTimedOutPeer(_ peerID: NearbyPeer.ID) -> NearbyPeer? {
        let state: (NearbyPeer, MCSession?)? = lock.withLock {
            guard var peer = peerStore[peerID], peer.state.isConnected else { return nil }

            NearbyPeerLifecycle.markDisconnected(&peer, at: .now)
            peerStore[peerID] = peer

            let session = sessions[peerID]
            sessions[peerID] = nil
            pingTasks[peerID]?.cancel()
            pingTasks[peerID] = nil
            timeoutTasks[peerID]?.cancel()
            timeoutTasks[peerID] = nil

            return (peer, session)
        }

        state?.1?.disconnect()
        return state?.0
    }

    private func markPeerDisconnected(_ peerID: NearbyPeer.ID) -> NearbyPeer? {
        lock.withLock {
            guard var peer = peerStore[peerID] else { return nil }
            NearbyPeerLifecycle.markDisconnected(&peer, at: .now)
            peerStore[peerID] = peer
            return peer
        }
    }

    private func markAllKnownPeersOffline() -> [NearbyPeer] {
        NearbyPeerLifecycle.markAllKnownPeersOffline(&peerStore, at: .now)
    }
}

extension NearbySession: MCNearbyServiceBrowserDelegate {
    public func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        let existingPeer = peer(for: peerID)
        let activeSessionExists = hasSession(for: peerID)
        let discoveryState = NearbyPeerLifecycle.discoveryState(existingPeer: existingPeer, activeSessionExists: activeSessionExists)
        let discoveredPeer = upsertPeer(peerID: peerID, discoveryInfo: info, state: discoveryState)
        eventBroker.emit(.peerDiscovered(discoveredPeer))

        guard shouldInvite(peerID) else {
            logger.debug("Waiting for \(peerID.displayName, privacy: .public) to initiate the nearby connection")
            return
        }

        guard shouldAutomaticallyInvite(existingPeer: existingPeer) else {
            logger.debug("Automatic connection disabled for \(peerID.displayName, privacy: .public)")
            return
        }

        guard !discoveredPeer.state.isConnectionAttemptInProgress else {
            return
        }

        let session = session(for: peerID)
        let invitedPeer = upsertPeer(peerID: peerID, state: .invited)
        eventBroker.emit(.peerInvited(invitedPeer))
        browser.invitePeer(peerID, to: session, withContext: nil, timeout: 30)
    }

    public func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        let peer = upsertPeer(peerID: peerID, state: .offline) {
            $0.disconnectedAt = .now
        }
        eventBroker.emit(.peerLost(peer))
    }

    public func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        eventBroker.emit(.error(.failedToStartBrowsing(error.localizedDescription)))
    }
}

extension NearbySession: MCNearbyServiceAdvertiserDelegate {
    public func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        let peer = upsertPeer(peerID: peerID, state: .connecting)
        eventBroker.emit(.invitationReceived(from: peer))

        switch configuration.invitationPolicy {
        case .automatic:
            invitationHandler(true, session(for: peerID))
        case .rejectAll:
            invitationHandler(false, nil)
        }
    }

    public func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        eventBroker.emit(.error(.failedToStartAdvertising(error.localizedDescription)))
    }
}

extension NearbySession: MCSessionDelegate {
    public func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        switch state {
        case .connecting:
            let peer = upsertPeer(peerID: peerID, state: .connecting)
            eventBroker.emit(.peerConnecting(peer))

        case .connected:
            let peer = upsertPeer(peerID: peerID, state: localProvisionedInfo.isEmpty ? .connected : .provisioned) {
                $0.lastConnectedAt = .now
                $0.disconnectedAt = nil
            }
            eventBroker.emit(.peerConnected(peer))
            startPing(for: peer)

            let provisionedInfo = lock.withLock { localProvisionedInfo }
            if !provisionedInfo.isEmpty {
                Task { [weak self] in
                    try? await self?.send(ProvisionMessage(info: provisionedInfo), to: peer)
                }
            }

        case .notConnected:
            stopPing(for: peerID.nearbyID)
            discardSession(for: peerID.nearbyID)
            let peer = upsertPeer(peerID: peerID, state: .disconnected) {
                $0.disconnectedAt = .now
            }
            eventBroker.emit(.peerDisconnected(peer))

        @unknown default:
            let peer = upsertPeer(peerID: peerID, state: .unknown)
            eventBroker.emit(.peerUpdated(peer))
        }
    }

    public func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        do {
            let envelope = try NearbyMessageEnvelope.decode(from: data)
            let message = try lock.withLock { try registry.decode(envelope) }

            if let provision = message as? ProvisionMessage {
                let peer = upsertPeer(peerID: peerID, state: .provisioned) {
                    $0.provisionedInfo = provision.info
                }
                eventBroker.emit(.peerUpdated(peer))
                return
            }

            if message is PingMessage {
                let peer = upsertPeer(peerID: peerID) {
                    $0.lastPingReceivedAt = .now
                }
                scheduleTimeout(for: peer.id, timeout: configuration.pingPolicy?.timeout)
                eventBroker.emit(.pingReceived(from: peer))
                return
            }

            let peer = upsertPeer(peerID: peerID)
            eventBroker.emit(.messageReceived(message, from: peer))
        } catch let error as NearbyError {
            eventBroker.emit(.error(error))
        } catch {
            eventBroker.emit(.error(.malformedMessage(error.localizedDescription)))
        }
    }

    public func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) { }

    public func session(
        _ session: MCSession,
        didStartReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        with progress: Progress
    ) { }

    public func session(
        _ session: MCSession,
        didFinishReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        at localURL: URL?,
        withError error: (any Error)?
    ) { }
}
