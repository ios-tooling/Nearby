import Foundation
import Security

struct NearbyPairingSnapshot: Sendable, Equatable {
    let revision: Data
    let payload: Data
}

protocol NearbyPairingStorageBackend: Sendable {
    func load(namespace: String) throws -> NearbyPairingSnapshot?

    /// Returns false only when a concurrent writer changed the expected revision.
    func replace(namespace: String, expected: Data?, with snapshot: NearbyPairingSnapshot) throws -> Bool
}

enum NearbyPairingStorageError: Error, LocalizedError {
    case invalidNamespace, invalidRecord, unsupportedVersion, concurrentUpdates
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidNamespace: "Invalid Nearby pairing storage namespace."
        case .invalidRecord: "Invalid Nearby pairing storage record."
        case .unsupportedVersion: "Unsupported Nearby pairing storage version."
        case .concurrentUpdates: "Concurrent updates prevented saving the Nearby pairing record."
        case .keychain(let status): "Nearby pairing Keychain operation failed (\(status))."
        }
    }
}

struct NearbyPairingKeychainBackend: NearbyPairingStorageBackend {
    func itemQuery(namespace: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "org.nearby.pairing.v1." + (Bundle.main.bundleIdentifier ?? "unbundled"),
            kSecAttrAccount: namespace,
            kSecUseDataProtectionKeychain: true,
            kSecAttrSynchronizable: false
        ]
    }

    func load(namespace: String) throws -> NearbyPairingSnapshot? {
        var query = itemQuery(namespace: namespace)
        query[kSecReturnAttributes] = true
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw NearbyPairingStorageError.keychain(status) }
        guard let attributes = item as? [CFString: Any],
              let revision = attributes[kSecAttrGeneric] as? Data, revision.count == 16,
              let payload = attributes[kSecValueData] as? Data,
              (attributes[kSecAttrAccessible] as? String) == (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        else { throw NearbyPairingStorageError.invalidRecord }
        return NearbyPairingSnapshot(revision: revision, payload: payload)
    }

    func replace(namespace: String, expected: Data?, with snapshot: NearbyPairingSnapshot) throws -> Bool {
        var query = itemQuery(namespace: namespace)
        let attributes: [CFString: Any] = [
            kSecAttrGeneric: snapshot.revision,
            kSecValueData: snapshot.payload,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status: OSStatus
        if let expected {
            // securityd matches the old revision and updates the payload and revision in one operation.
            query[kSecAttrGeneric] = expected
            status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            if status == errSecItemNotFound { return false }
        } else {
            query.merge(attributes) { _, value in value }
            status = SecItemAdd(query as CFDictionary, nil)
            if status == errSecDuplicateItem { return false }
        }
        guard status == errSecSuccess else { throw NearbyPairingStorageError.keychain(status) }
        return true
    }
}

/// The observation ends when cancelled or released. A callback already in flight may finish.
final class NearbyPairingObservation: Sendable {
    private let cancelAction: @Sendable () -> Void

    init(cancel: @escaping @Sendable () -> Void) { cancelAction = cancel }
    func cancel() { cancelAction() }
    deinit { cancelAction() }
}

private final class NearbyPairingCoordinator: @unchecked Sendable {
    static let shared = NearbyPairingCoordinator()
    let lock = NSLock()
    // Accessed only while holding lock. Callbacks run after the transaction releases it.
    var observers: [String: [UUID: @Sendable () -> Void]] = [:]

    func observe(namespace: String, _ callback: @escaping @Sendable () -> Void) -> NearbyPairingObservation {
        let id = UUID()
        lock.withLock { observers[namespace, default: [:]][id] = callback }
        return NearbyPairingObservation { [self] in
            lock.withLock {
                observers[namespace]?[id] = nil
                if observers[namespace]?.isEmpty == true { observers[namespace] = nil }
            }
        }
    }
}

final class NearbyPairingStorage: @unchecked Sendable {
    static let defaultNamespace = "default"

    private struct Envelope: Codable {
        let version: Int
        let state: NearbyPairingState
    }

    private let namespace: String
    private let backend: any NearbyPairingStorageBackend
    private let coordinator = NearbyPairingCoordinator.shared
    // Protected by coordinator.lock. Each read still consults the backend before reusing this state.
    private var cache: (snapshot: NearbyPairingSnapshot, state: NearbyPairingState)?

    init() {
        namespace = Self.defaultNamespace
        backend = NearbyPairingKeychainBackend()
    }

    init(namespace: String, backend: any NearbyPairingStorageBackend = NearbyPairingKeychainBackend()) throws {
        guard (1...255).contains(namespace.utf8.count),
              !namespace.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw NearbyPairingStorageError.invalidNamespace }
        self.namespace = namespace
        self.backend = backend
    }

    func observeChanges(_ observer: @escaping @Sendable () -> Void) -> NearbyPairingObservation {
        coordinator.observe(namespace: namespace, observer)
    }

    func read() throws -> NearbyPairingState { try transaction { $0 } }

    /// The closure can run again after a competing process commits. Keep side effects outside it.
    func transaction<Result>(_ update: (inout NearbyPairingState) throws -> Result) throws -> Result {
        let (result, observers) = try coordinator.lock.withLock {
            for _ in 0..<16 {
                let previous = try backend.load(namespace: namespace)
                let original: NearbyPairingState
                if let previous {
                    original = try validatedState(for: previous)
                } else {
                    original = try NearbyPairingState.fresh()
                }
                var state = original
                let result = try update(&state)
                if previous != nil && state == original { return (result, [@Sendable () -> Void]()) }

                try state.validate()
                let data = try JSONEncoder().encode(Envelope(version: 1, state: state))
                let revision = withUnsafeBytes(of: UUID().uuid) { Data($0) }
                let next = NearbyPairingSnapshot(revision: revision, payload: data)
                if try backend.replace(namespace: namespace, expected: previous?.revision, with: next) {
                    cache = (next, state)
                    let observers = coordinator.observers[namespace]?.values.map { $0 } ?? []
                    return (result, observers)
                }
            }
            throw NearbyPairingStorageError.concurrentUpdates
        }
        for observer in observers { observer() }
        return result
    }

    private func validatedState(for snapshot: NearbyPairingSnapshot) throws -> NearbyPairingState {
        if let cache, cache.snapshot == snapshot { return cache.state }
        let envelope = try JSONDecoder().decode(Envelope.self, from: snapshot.payload)
        guard envelope.version == 1 else { throw NearbyPairingStorageError.unsupportedVersion }
        try envelope.state.validate()
        cache = (snapshot, envelope.state)
        return envelope.state
    }
}
