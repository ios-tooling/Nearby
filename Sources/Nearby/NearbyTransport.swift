import Foundation
import NearbyCore

// Each transport belongs to one start/stop generation. A connection ID denotes one socket.
protocol NearbyTransport: Sendable {
    func start(discoveryInfo: [String: String]) throws
    func stop()
    func updateDiscoveryInfo(_ info: [String: String]) throws
    func connect(to peerID: String) throws -> any NearbyConnection
}

enum NearbyNetworkEvent: Sendable {
    case found(id: String, displayName: String, discoveryInfo: [String: String], role: NearbyConfiguration.Role)
    case lost(id: String)
    case incoming(any NearbyConnection)
    case error(NearbyError)
    case failed(NearbyError)
}

protocol NearbyConnection: Sendable {
    var id: UUID { get }
    func start(onEvent: @escaping @Sendable (NearbyConnectionEvent) -> Void)
    func cancel()
    func send(_ data: Data, completion: @escaping @Sendable (Result<Void, any Error>) -> Void)
}

extension NearbyConnection {
    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { continuation in
            send(data) { continuation.resume(with: $0) }
        }
    }
}

enum NearbyConnectionEvent: Sendable {
    case ready
    case frame(Data)
    case closed((any Error)?)
}
