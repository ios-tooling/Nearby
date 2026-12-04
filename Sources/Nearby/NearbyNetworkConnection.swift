import Foundation
import Network
import NearbyCore

final class NearbyNetworkConnection: NearbyConnection, @unchecked Sendable {
    let id = UUID()
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var authenticated = false
    private var cancelled = false
    // The decoder and the terminal event flag are confined to the Network callback queue.
    private var decoder = NearbyFrame.Decoder()
    private var finished = false

    init(_ connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    deinit { connection.cancel() }

    func start(onEvent: @escaping @Sendable (NearbyConnectionEvent) -> Void) {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !finished else { return }
            switch state {
            case .ready:
                guard NearbyTLS.authenticated(connection) else {
                    finish(NearbyError.connectionFailed("TLS did not negotiate the required pre-shared key cipher suite."), onEvent: onEvent)
                    return
                }
                let active = lock.withLock {
                    authenticated = !cancelled
                    return authenticated
                }
                guard active else { return }
                onEvent(.ready)
                receive(onEvent: onEvent)
            case .failed(let error), .waiting(let error):
                finish(error, onEvent: onEvent)
            case .cancelled:
                finish(nil, onEvent: onEvent)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func cancel() {
        lock.withLock { cancelled = true }
        connection.cancel()
    }

    func send(_ data: Data, completion: @escaping @Sendable (Result<Void, any Error>) -> Void) {
        guard lock.withLock({ authenticated && !cancelled }) else {
            completion(.failure(NearbyError.failedToSendMessage("Connection is not authenticated and ready.")))
            return
        }

        do {
            let frame = try NearbyFrame.encode(data)
            connection.send(content: frame, completion: .contentProcessed { error in
                if let error { completion(.failure(error)) }
                else { completion(.success(())) }
            })
        } catch {
            completion(.failure(error))
        }
    }

    private func receive(onEvent: @escaping @Sendable (NearbyConnectionEvent) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, eof, error in
            guard let self, !finished, !lock.withLock({ cancelled }) else { return }
            do {
                if let data {
                    try decoder.receive(data) { frame in
                        if !lock.withLock({ cancelled }) { onEvent(.frame(frame)) }
                    }
                }
                if let error { throw error }
                if eof {
                    try decoder.finish()
                    finish(nil, onEvent: onEvent)
                } else {
                    receive(onEvent: onEvent)
                }
            } catch {
                finish(error, onEvent: onEvent)
            }
        }
    }

    private func finish(_ error: (any Error)?, onEvent: @Sendable (NearbyConnectionEvent) -> Void) {
        guard !finished else { return }
        finished = true
        cancel()
        onEvent(.closed(error))
    }
}
