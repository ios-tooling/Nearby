import CryptoKit
import Foundation

/// Explicitly enrolls trusted peers over a confidential, trusted out-of-band channel.
/// Each process using the default controller sees the same installation identity in its app's Keychain.
public struct NearbyPairing: Sendable {
    private let storage: NearbyPairingStorage
    private let keys = NearbyPairingKeys()
    private let clock: @Sendable () -> Date

    public init() {
        storage = NearbyPairingStorage()
        clock = { Date() }
    }

    init(storage: NearbyPairingStorage, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.storage = storage
        self.clock = clock
    }

    private var now: Int64 { Int64(clock().timeIntervalSince1970) }

    /// Returns an unverified display identity for a user reviewing a received invitation.
    public static func inspectInvitation(_ invitation: String) throws -> NearbyTrustedPeer {
        let value = try NearbyPairingWire.invitation(invitation)
        try value.checkTime(Int64(Date().timeIntervalSince1970))
        return value.issuer.peer
    }

    /// Returns the claimed responder identity for review. Only confirmation authenticates it.
    public static func inspectResponse(_ response: String) throws -> NearbyTrustedPeer {
        try NearbyPairingWire.response(response).responder.peer
    }

    /// Creates a five-minute, single-use invitation and invalidates any previous outstanding invitation.
    public func createInvitation(displayName: String) throws -> String {
        try storage.transaction { state in
            let invitation = try NearbyPairingInvitation(
                id: UUID(), issuer: state.identity(displayName: displayName),
                expires: now + NearbyPairingWire.lifetime,
                secret: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            )
            state.pending = invitation
            return try NearbyPairingWire.encode(invitation, prefix: NearbyPairingWire.invitePrefix)
        }
    }

    /// Approves the issuer locally and creates a response to return to the issuer for explicit approval.
    /// Reimporting the same invitation while the exact enrollment is active redisplays its original response.
    public func acceptInvitation(_ invitation: String, displayName: String) throws -> String {
        let offer = try NearbyPairingWire.invitation(invitation)
        return try storage.transaction { state in
            let current = now
            try offer.checkTime(current)
            let local = try state.identity(displayName: displayName)
            try state.checkPin(offer.issuer, local: local)
            let response: NearbyPairingResponse
            if let receipt = state.receipts[offer.id] {
                guard receipt.fingerprint == offer.fingerprint,
                      let previous = receipt.response,
                      state.peers[offer.issuer.peer.id]?.invitationID == offer.id else {
                    throw NearbyPairingError.alreadyUsed
                }
                response = previous
            } else {
                try state.prepareReceipt(at: current)
                let nonce = UUID()
                let transcript = NearbyPairingWire.transcript(offer, local, nonce)
                let salt = NearbyPairingWire.salt(offer, transcript: transcript)
                let key = try NearbyPairingWire.key(privateKey: state.privateKey, peerKey: offer.issuer.publicKey,
                                                     salt: salt, purpose: .response)
                response = NearbyPairingResponse(invitationID: offer.id, responder: local, nonce: nonce,
                    proof: Data(HMAC<SHA256>.authenticationCode(for: transcript, using: key)))
                state.receipts[offer.id] = NearbyPairingReceipt(issuerID: offer.issuer.peer.id, expires: offer.expires,
                                                               fingerprint: offer.fingerprint, response: response)
                state.peers[offer.issuer.peer.id] = NearbyPairingRecord(identity: offer.issuer, invitationID: offer.id, salt: salt)
            }
            return try NearbyPairingWire.encode(response, prefix: NearbyPairingWire.responsePrefix)
        }
    }

    /// Authenticates the returned response with the outstanding invitation and atomically records the responder.
    @discardableResult
    public func confirmResponse(_ response: String) throws -> NearbyTrustedPeer {
        let answer = try NearbyPairingWire.response(response)
        return try storage.transaction { state in
            guard let offer = state.pending, offer.id == answer.invitationID else {
                throw NearbyPairingError.noPendingInvitation
            }
            try offer.checkTime(now)
            let transcript = NearbyPairingWire.transcript(offer, answer.responder, answer.nonce)
            let salt = NearbyPairingWire.salt(offer, transcript: transcript)
            let key = try NearbyPairingWire.key(privateKey: state.privateKey, peerKey: answer.responder.publicKey,
                                                salt: salt, purpose: .response)
            guard HMAC<SHA256>.isValidAuthenticationCode(answer.proof, authenticating: transcript, using: key) else {
                throw NearbyPairingError.authenticationFailed
            }
            try state.checkPin(answer.responder, local: offer.issuer)
            let peer = answer.responder.peer
            state.peers[peer.id] = NearbyPairingRecord(identity: answer.responder, invitationID: offer.id, salt: salt)
            state.pending = nil
            return peer
        }
    }

    /// Cancels the issuer's outstanding invitation or remembers the recipient's refusal until expiry.
    public func rejectInvitation(_ invitation: String) throws {
        let offer = try NearbyPairingWire.invitation(invitation)
        try storage.transaction { state in
            if offer.issuer.peer.id == state.id {
                guard state.pending == offer else { throw NearbyPairingError.noPendingInvitation }
                state.pending = nil
            } else {
                let current = now
                try offer.checkTime(current)
                if let receipt = state.receipts[offer.id] {
                    guard receipt.response == nil, receipt.fingerprint == offer.fingerprint else {
                        throw NearbyPairingError.alreadyUsed
                    }
                    return
                }
                try state.prepareReceipt(at: current)
                state.receipts[offer.id] = NearbyPairingReceipt(issuerID: offer.issuer.peer.id, expires: offer.expires,
                                                               fingerprint: offer.fingerprint, response: nil)
            }
        }
    }

    public func trustedPeers() throws -> [NearbyTrustedPeer] {
        try storage.read().peers.values.map(\.identity.peer).sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// Removes local trust immediately. A new invitation and approval are required to re-enroll.
    public func revoke(_ peerID: UUID) throws {
        try storage.transaction { state in
            if state.peers.removeValue(forKey: peerID) != nil {
                // An outstanding invitation is unbound until a response is approved.
                state.pending = nil
            }
        }
    }

    func localID() throws -> UUID { try storage.read().id }

    func sessionKey(for peerID: UUID) throws -> Data? {
        try keys.key(for: peerID, in: storage.read())
    }

    func observeChanges(_ observer: @escaping @Sendable () -> Void) throws -> @Sendable () -> Void {
        let observation = storage.observeChanges(observer)
        return { observation.cancel() }
    }
}

// Match every input against a successful, current store read before reusing an ECDH result.
private final class NearbyPairingKeys: @unchecked Sendable {
    private struct Entry {
        let record: NearbyPairingRecord
        let key: Data
    }

    private let lock = NSLock()
    private var privateKey: Data?
    private var entries: [UUID: Entry] = [:]

    func key(for peerID: UUID, in state: NearbyPairingState) throws -> Data? {
        try lock.withLock {
            if privateKey != state.privateKey {
                entries.removeAll()
                privateKey = state.privateKey
            }
            guard let record = state.peers[peerID] else {
                entries[peerID] = nil
                return nil
            }
            if let existing = entries[peerID], existing.record == record { return existing.key }
            let key = try NearbyPairingWire.key(privateKey: state.privateKey, peerKey: record.identity.publicKey,
                                               salt: record.salt, purpose: .tls).withUnsafeBytes { Data($0) }
            if entries.count >= NearbyPairingState.maxPeers { entries = entries.filter { state.peers[$0.key] != nil } }
            entries[peerID] = Entry(record: record, key: key)
            return key
        }
    }
}
