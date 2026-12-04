import Foundation
import Security
import Testing
@testable import Nearby

struct NearbyPairingStorageTests {
    @Test func sharedNamespaceReloadsIdentityAndTransactionsRollBackOnFailure() throws {
        let backend = NearbyPairingMemoryBackend()
        let namespace = UUID().uuidString
        let first = try NearbyPairingStorage(namespace: namespace, backend: backend)
        let second = try NearbyPairingStorage(namespace: namespace, backend: backend)
        let original = try first.read()
        let initialRecord = try #require(backend.load(namespace: namespace))
        #expect(try second.read() == original)
        #expect(backend.load(namespace: namespace) == initialRecord)

        #expect(throws: Refused.self) {
            try second.transaction { state in
                state = try .fresh()
                throw Refused()
            }
        }
        #expect(backend.load(namespace: namespace) == initialRecord)
        #expect(try first.read() == original)
        let other = try NearbyPairingStorage(namespace: UUID().uuidString, backend: backend)
        #expect(try other.read() != original)
    }

    @Test func corruptRecordIsNeverReinitialized() throws {
        let backend = NearbyPairingMemoryBackend()
        let namespace = UUID().uuidString
        let storage = try NearbyPairingStorage(namespace: namespace, backend: backend)
        _ = try storage.read()
        let saved = try #require(backend.load(namespace: namespace))
        let corrupt = NearbyPairingSnapshot(revision: saved.revision, payload: Data([0xff]))
        #expect(backend.replace(namespace: namespace, expected: saved.revision, with: corrupt))
        #expect(throws: (any Error).self) { try storage.read() }
        #expect(backend.load(namespace: namespace) == corrupt)
    }

    @Test func failedKeychainAccessNeverCreatesAnIdentity() throws {
        let storage = try NearbyPairingStorage(namespace: UUID().uuidString, backend: LockedBackend())
        #expect(throws: NearbyPairingStorageError.self) { try storage.read() }
    }

    @Test func compareAndSwapRetriesWithWinningIdentity() throws {
        let backend = NearbyPairingMemoryBackend()
        let namespace = UUID().uuidString
        let initial = try NearbyPairingStorage(namespace: namespace, backend: backend)
        let winner = try initial.read()
        let winnerRecord = try #require(backend.load(namespace: namespace))

        let race = RaceBackend(winner: winnerRecord)
        let competing = try NearbyPairingStorage(namespace: namespace, backend: race)
        #expect(try competing.read() == winner)
    }

    @Test func staleWriterRetriesAgainstLatestRecordBeforeReturningItsResult() throws {
        let namespace = UUID().uuidString
        let backend = NearbyPairingMemoryBackend()
        let donor = try NearbyPairingStorage(namespace: namespace, backend: backend)
        let original = try donor.read()
        let originalRecord = try #require(backend.load(namespace: namespace))
        try donor.transaction { $0 = try .fresh() }
        let winningState = try donor.read()
        let winningRecord = try #require(backend.load(namespace: namespace))
        #expect(original != winningState)

        let race = RaceBackend(winner: winningRecord, stale: originalRecord)
        let storage = try NearbyPairingStorage(namespace: namespace, backend: race)
        #expect(try storage.read() == original)
        let previous = try storage.transaction { state in
            let previous = state
            state = try .fresh()
            return previous
        }
        #expect(previous == winningState)
        #expect(try storage.read() != winningState)
    }

    @Test func observesCommittedChangesAcrossInstancesAndCanRereadInsideCallback() throws {
        let backend = NearbyPairingMemoryBackend()
        let namespace = UUID().uuidString
        let first = try NearbyPairingStorage(namespace: namespace, backend: backend)
        let second = try NearbyPairingStorage(namespace: namespace, backend: backend)
        let other = try NearbyPairingStorage(namespace: UUID().uuidString, backend: backend)
        _ = try first.read()

        let counter = Counter()
        let observation = second.observeChanges {
            #expect(throws: Never.self) { _ = try second.read() }
            counter.increment()
        }
        _ = try other.read()
        _ = try first.read()
        #expect(counter.value == 0)

        try first.transaction { $0 = try .fresh() }
        #expect(counter.value == 1)
        observation.cancel()
        try first.transaction { $0 = try .fresh() }
        #expect(counter.value == 1)
    }

    @Test func namespaceHasABoundedKeychainRepresentation() {
        for namespace in ["", String(repeating: "a", count: 256), "null\u{0}byte"] {
            #expect(throws: NearbyPairingStorageError.self) {
                try NearbyPairingStorage(namespace: namespace, backend: NearbyPairingMemoryBackend())
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARBY_KEYCHAIN_TEST"] == "1",
                   "Enable in a signed test host with data-protection Keychain access."))
    func liveKeychainRejectsStaleRevisions() throws {
        let namespace = UUID().uuidString
        let backend = NearbyPairingKeychainBackend()
        let first = NearbyPairingSnapshot(revision: Data(repeating: 1, count: 16), payload: Data([1]))
        let second = NearbyPairingSnapshot(revision: Data(repeating: 2, count: 16), payload: Data([2]))
        let inserted = try backend.replace(namespace: namespace, expected: nil, with: first)
        try #require(inserted)
        defer { #expect(SecItemDelete(backend.itemQuery(namespace: namespace) as CFDictionary) == errSecSuccess) }
        #expect(try backend.load(namespace: namespace) == first)
        #expect(try !backend.replace(namespace: namespace, expected: nil, with: second))
        #expect(try backend.replace(namespace: namespace, expected: first.revision, with: second))
        #expect(try !backend.replace(namespace: namespace, expected: first.revision, with: first))
        #expect(try backend.load(namespace: namespace) == second)
    }

    private struct Refused: Error {}

    private struct LockedBackend: NearbyPairingStorageBackend {
        func load(namespace: String) throws -> NearbyPairingSnapshot? {
            throw NearbyPairingStorageError.keychain(errSecInteractionNotAllowed)
        }
        func replace(namespace: String, expected: Data?, with snapshot: NearbyPairingSnapshot) -> Bool {
            Issue.record("A failed Keychain read must stop the transaction before writing.")
            return false
        }
    }

    /// A second process wins exactly once, between load and replace.
    private final class RaceBackend: NearbyPairingStorageBackend, @unchecked Sendable {
        private let lock = NSLock()
        private var stored: NearbyPairingSnapshot?
        private var winner: NearbyPairingSnapshot?

        init(winner: NearbyPairingSnapshot, stale: NearbyPairingSnapshot? = nil) {
            self.winner = winner
            self.stored = stale
        }

        func load(namespace: String) -> NearbyPairingSnapshot? { lock.withLock { stored } }
        func replace(namespace: String, expected: Data?, with snapshot: NearbyPairingSnapshot) -> Bool {
            lock.withLock {
                if let winner {
                    stored = winner
                    self.winner = nil
                }
                guard stored?.revision == expected else { return false }
                stored = snapshot
                return true
            }
        }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        func increment() { lock.withLock { count += 1 } }
    }
}
