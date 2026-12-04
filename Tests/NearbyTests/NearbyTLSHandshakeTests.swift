#if os(macOS)
import Foundation
import Network
import Testing
@testable import Nearby

struct NearbyTLSHandshakeTests {
    private enum Peer: CaseIterable {
        case client, server

        var payload: Data { Data(String(describing: self).utf8) }
        var remotePayload: Data { self == .client ? Peer.server.payload : Peer.client.payload }
    }

    private enum Event {
        case listening(NWEndpoint.Port)
        case listenerFailed(NWError)
        case accepted(NWConnection)
        case ready(Peer, authenticated: Bool)
        case failed(Peer, NWError)
        case received(Peer, Data?, NWError?)
        case timedOut
    }

    @Test(arguments: [true, false])
    func loopbackHandshake(keysMatch: Bool) async throws {
        let backend = NearbyPairingMemoryBackend()
        let serverStore = try NearbyPairingStorage(namespace: UUID().uuidString, backend: backend)
        let clientStore = try NearbyPairingStorage(namespace: UUID().uuidString, backend: backend)
        let serverPairing = NearbyPairing(storage: serverStore)
        let clientPairing = NearbyPairing(storage: clientStore)
        let serverID = try serverPairing.localID()
        let clientID = try clientPairing.localID()
        func enroll() throws {
            let invite = try serverPairing.createInvitation(displayName: "Mac")
            let response = try clientPairing.acceptInvitation(invite, displayName: "Phone")
            try serverPairing.confirmResponse(response)
        }
        try enroll()
        let clientKey = try #require(try clientPairing.sessionKey(for: serverID))
        if !keysMatch {
            try serverPairing.revoke(clientID)
            try enroll()
        }
        let listenerKey = try #require(try serverPairing.sessionKey(for: clientID))
        let listenerParameters = try NearbyTLS.parameters(for: .init(sharedKey: listenerKey))
        let clientParameters = try NearbyTLS.parameters(for: .init(sharedKey: clientKey))
        let host = NWEndpoint.Host.ipv4(.loopback)
        listenerParameters.requiredLocalEndpoint = .hostPort(host: host, port: .any)
        let listener = try NWListener(using: listenerParameters)
        let queue = DispatchQueue(label: "NearbyTLSHandshakeTests")
        let (events, continuation) = AsyncStream<Event>.makeStream()
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            continuation.yield(.timedOut)
        }
        var client: NWConnection?
        var server: NWConnection?
        defer {
            timeout.cancel()
            continuation.finish()
            client?.cancel()
            server?.cancel()
            listener.cancel()
        }

        listener.stateUpdateHandler = { [weak listener] state in
            switch state {
            case .ready:
                if let port = listener?.port { continuation.yield(.listening(port)) }
            case .failed(let error), .waiting(let error):
                continuation.yield(.listenerFailed(error))
            default:
                break
            }
        }
        listener.newConnectionHandler = { connection in continuation.yield(.accepted(connection)) }
        listener.start(queue: queue)

        let peers = Set(Peer.allCases)
        var ready: Set<Peer> = []
        var failed: Set<Peer> = []
        var received: Set<Peer> = []
        var sawTLSFailure = false
        for await event in events {
            switch event {
            case .listening(let port):
                let connection = NWConnection(host: host, port: port, using: clientParameters)
                client = connection
                Self.start(connection, as: .client, on: queue, events: continuation)
            case .listenerFailed(let error):
                Issue.record("Loopback listener failed: \(error)")
                return
            case .accepted(let connection):
                server = connection
                Self.start(connection, as: .server, on: queue, events: continuation)
            case .ready(let peer, let authenticated):
                try #require(keysMatch, "\(peer) became ready with mismatched keys")
                try #require(authenticated, "\(peer) did not negotiate authenticated TLS")
                ready.insert(peer)
            case .failed(let peer, let error):
                try #require(!keysMatch, "\(peer) failed with matching keys: \(error)")
                if case .tls = error { sawTLSFailure = true }
                failed.insert(peer)
            case .received(let peer, let data, let error):
                if keysMatch {
                    #expect(error == nil)
                    #expect(data == peer.remotePayload)
                } else {
                    #expect(data?.isEmpty != false, "\(peer) received bytes with mismatched keys")
                }
                received.insert(peer)
            case .timedOut:
                Issue.record("Loopback test timed out. Ready: \(ready). Failed: \(failed). Received callback: \(received).")
                return
            }

            if keysMatch, ready == peers, received == peers { return }
            if !keysMatch, failed == peers, received == peers {
                #expect(sawTLSFailure)
                return
            }
        }
    }

    private static func start(
        _ connection: NWConnection,
        as peer: Peer,
        on queue: DispatchQueue,
        events: AsyncStream<Event>.Continuation
    ) {
        connection.stateUpdateHandler = { [weak connection] state in
            switch state {
            case .ready:
                if let connection {
                    events.yield(.ready(peer, authenticated: NearbyTLS.authenticated(connection)))
                }
            case .failed(let error), .waiting(let error):
                events.yield(.failed(peer, error))
            default:
                break
            }
        }
        let payloadLength = peer.remotePayload.count
        connection.receive(minimumIncompleteLength: payloadLength, maximumLength: payloadLength) { data, _, _, error in
            events.yield(.received(peer, data, error))
        }
        // Queue data during the handshake so the mismatch case tests what Network delivers.
        connection.send(content: peer.payload, completion: .contentProcessed { _ in })
        connection.start(queue: queue)
    }
}
#endif
