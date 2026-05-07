import Foundation

public final class NearbyEventBroker: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<NearbyEvent>.Continuation] = [:]

    public init() { }

    public func stream() -> AsyncStream<NearbyEvent> {
        AsyncStream { continuation in
            let id = UUID()

            lock.withLock {
                continuations[id] = continuation
            }

            continuation.onTermination = { [weak self] _ in
                self?.lock.withLock {
                    self?.continuations[id] = nil
                }
            }
        }
    }

    public func emit(_ event: NearbyEvent) {
        let continuations = lock.withLock { Array(self.continuations.values) }
        for continuation in continuations {
            continuation.yield(event)
        }
    }

    public func finish() {
        let continuations = lock.withLock {
            let continuations = Array(self.continuations.values)
            self.continuations = [:]
            return continuations
        }

        for continuation in continuations {
            continuation.finish()
        }
    }
}
