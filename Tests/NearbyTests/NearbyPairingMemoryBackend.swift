import Foundation
@testable import Nearby

final class NearbyPairingMemoryBackend: NearbyPairingStorageBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: NearbyPairingSnapshot] = [:]

    func load(namespace: String) -> NearbyPairingSnapshot? {
        lock.withLock { items[namespace] }
    }

    func replace(namespace: String, expected: Data?, with snapshot: NearbyPairingSnapshot) -> Bool {
        lock.withLock {
            guard items[namespace]?.revision == expected else { return false }
            items[namespace] = snapshot
            return true
        }
    }
}
