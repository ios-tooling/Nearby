import CryptoKit
import Foundation

struct NearbyPairingRecord: Codable, Equatable, Sendable {
    let identity: NearbyPairingIdentity
    let invitationID: UUID
    let salt: Data
}

/// Retained until expiry, including after revocation. A nil response records a refusal.
struct NearbyPairingReceipt: Codable, Equatable, Sendable {
    let issuerID: UUID
    let expires: Int64
    let fingerprint: Data
    let response: NearbyPairingResponse?
}

struct NearbyPairingState: Codable, Equatable, Sendable {
    let id: UUID
    let privateKey: Data
    var pending: NearbyPairingInvitation?
    var peers: [UUID: NearbyPairingRecord] = [:]
    var receipts: [UUID: NearbyPairingReceipt] = [:]

    static let maxPeers = 128
    static let maxReceipts = 512

    static func fresh() throws -> Self {
        Self(id: UUID(), privateKey: P256.KeyAgreement.PrivateKey().rawRepresentation)
    }

    func identity(displayName: String) throws -> NearbyPairingIdentity {
        try NearbyPairingWire.validateName(displayName)
        let key = try P256.KeyAgreement.PrivateKey(rawRepresentation: privateKey)
        return NearbyPairingIdentity(peer: NearbyTrustedPeer(id: id, displayName: displayName),
                                     publicKey: key.publicKey.compressedRepresentation)
    }

    func validate() throws {
        guard let key = try? P256.KeyAgreement.PrivateKey(rawRepresentation: privateKey),
              peers.count <= Self.maxPeers, receipts.count <= Self.maxReceipts else {
            throw NearbyPairingError.invalidState
        }
        let publicKey = key.publicKey.compressedRepresentation
        if let pending {
            try pending.validate()
            guard pending.issuer.peer.id == id, pending.issuer.publicKey == publicKey else {
                throw NearbyPairingError.invalidState
            }
        }
        var keys: Set<Data> = [publicKey]
        for (peerID, record) in peers {
            try record.identity.validate()
            guard record.identity.peer.id == peerID, peerID != id, record.salt.count == 32,
                  keys.insert(record.identity.publicKey).inserted else { throw NearbyPairingError.invalidState }
        }
        for (inviteID, receipt) in receipts {
            guard receipt.expires > 0, receipt.fingerprint.count == 32, receipt.issuerID != id else {
                throw NearbyPairingError.invalidState
            }
            if let response = receipt.response {
                try response.validate()
                guard response.invitationID == inviteID, response.responder.peer.id == id,
                      response.responder.publicKey == publicKey else { throw NearbyPairingError.invalidState }
            }
        }
    }

    func checkPin(_ remote: NearbyPairingIdentity, local: NearbyPairingIdentity) throws {
        guard remote.peer.id != id, remote.publicKey != local.publicKey else { throw NearbyPairingError.selfPairing }
        if let existing = peers[remote.peer.id] {
            guard existing.identity.publicKey == remote.publicKey else { throw NearbyPairingError.identityChanged }
        } else {
            guard !peers.values.contains(where: { $0.identity.publicKey == remote.publicKey }) else {
                throw NearbyPairingError.identityChanged
            }
            guard peers.count < Self.maxPeers else { throw NearbyPairingError.storageLimit }
        }
    }

    mutating func prepareReceipt(at now: Int64) throws {
        receipts = receipts.filter { $0.value.expires > now }
        guard receipts.count < Self.maxReceipts else { throw NearbyPairingError.storageLimit }
    }
}
