import CryptoKit
import Foundation

/// Identity claimed in an enrollment code, or pinned by a completed local approval.
public struct NearbyTrustedPeer: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let displayName: String
}

public enum NearbyPairingError: Error, Equatable, LocalizedError, Sendable {
    case invalidCode
    case invalidName
    case expired
    case noPendingInvitation
    case alreadyUsed
    case selfPairing
    case identityChanged
    case authenticationFailed
    case storageLimit
    case invalidState

    public var errorDescription: String? {
        switch self {
        case .invalidCode: "The pairing code is invalid or uses an unsupported version."
        case .invalidName: "Enter a device name of 1–128 UTF-8 bytes without control characters."
        case .expired: "The invitation expired. Create a new invitation."
        case .noPendingInvitation: "This response or invitation does not match the outstanding invitation."
        case .alreadyUsed: "This invitation has already been used or rejected. Create a new invitation."
        case .selfPairing: "A device cannot pair with its own installation identity."
        case .identityChanged: "The device identity conflicts with a trusted peer. Revoke the old peer before pairing."
        case .authenticationFailed: "The response could not be authenticated."
        case .storageLimit: "The pairing store has reached its limit."
        case .invalidState: "The saved pairing identity or peer records are invalid."
        }
    }
}

struct NearbyPairingIdentity: Codable, Equatable, Sendable {
    let peer: NearbyTrustedPeer
    let publicKey: Data

    func validate() throws {
        try NearbyPairingWire.validateName(peer.displayName)
        guard publicKey.count == 33,
              (try? P256.KeyAgreement.PublicKey(compressedRepresentation: publicKey)) != nil else {
            throw NearbyPairingError.invalidCode
        }
    }
}

struct NearbyPairingInvitation: Codable, Equatable, Sendable {
    let id: UUID
    let issuer: NearbyPairingIdentity
    let expires: Int64
    let secret: Data

    func validate() throws {
        try issuer.validate()
        guard secret.count == 32, expires > 0 else { throw NearbyPairingError.invalidCode }
    }

    func checkTime(_ now: Int64) throws {
        guard expires > now else { throw NearbyPairingError.expired }
        // Bound retention even for untrusted, future-dated invitations. Allow one minute of clock skew.
        guard expires <= now + NearbyPairingWire.lifetime + 60 else { throw NearbyPairingError.invalidCode }
    }

    var transcript: Data {
        NearbyPairingWire.fields([
            Data("Nearby/invitation/v1".utf8), Data(id.uuidString.utf8),
            Data(issuer.peer.id.uuidString.utf8), issuer.publicKey, Data(issuer.peer.displayName.utf8),
            Data(String(expires).utf8)
        ])
    }

    var fingerprint: Data {
        Data(HMAC<SHA256>.authenticationCode(for: transcript, using: SymmetricKey(data: secret)))
    }
}

struct NearbyPairingResponse: Codable, Equatable, Sendable {
    let invitationID: UUID
    let responder: NearbyPairingIdentity
    let nonce: UUID
    let proof: Data

    func validate() throws {
        try responder.validate()
        guard proof.count == 32 else { throw NearbyPairingError.invalidCode }
    }
}

enum NearbyPairingWire {
    static let lifetime: Int64 = 300
    static let invitePrefix = "nearby-invite-v1."
    static let responsePrefix = "nearby-response-v1."

    static func validateName(_ name: String) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.utf8.count <= 128,
              name.rangeOfCharacter(from: .controlCharacters) == nil else { throw NearbyPairingError.invalidName }
    }

    static func encode(_ value: some Encodable, prefix: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return prefix + (try encoder.encode(value)).base64EncodedString()
    }

    static func decode<T: Decodable>(_ text: String, prefix: String, as type: T.Type) throws -> T {
        guard text.utf8.count <= 4096 else { throw NearbyPairingError.invalidCode }
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.hasPrefix(prefix),
              let data = Data(base64Encoded: String(token.dropFirst(prefix.count))),
              let value = try? JSONDecoder().decode(type, from: data) else { throw NearbyPairingError.invalidCode }
        return value
    }

    static func invitation(_ token: String) throws -> NearbyPairingInvitation {
        let value = try decode(token, prefix: invitePrefix, as: NearbyPairingInvitation.self)
        try value.validate()
        return value
    }

    static func response(_ token: String) throws -> NearbyPairingResponse {
        let value = try decode(token, prefix: responsePrefix, as: NearbyPairingResponse.self)
        try value.validate()
        return value
    }

    /// Each field is length-prefixed, independent of JSON ordering, UUID case or the user's locale.
    static func fields(_ parts: [Data]) -> Data {
        var result = Data()
        for part in parts {
            withUnsafeBytes(of: UInt32(part.count).bigEndian) { result.append(contentsOf: $0) }
            result.append(part)
        }
        return result
    }

    static func transcript(_ invitation: NearbyPairingInvitation, _ responder: NearbyPairingIdentity, _ nonce: UUID) -> Data {
        fields([Data("Nearby/enrollment/v1".utf8), invitation.transcript,
                Data(responder.peer.id.uuidString.utf8), responder.publicKey, Data(responder.peer.displayName.utf8),
                Data(nonce.uuidString.utf8)])
    }

    static func salt(_ invitation: NearbyPairingInvitation, transcript: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: transcript, using: SymmetricKey(data: invitation.secret)))
    }

    enum Purpose: String {
        case response = "Nearby/response-authentication/v1"
        case tls = "Nearby/pairwise-tls-psk/v1"
    }

    static func key(privateKey: Data, peerKey: Data, salt: Data, purpose: Purpose) throws -> SymmetricKey {
        let own = try P256.KeyAgreement.PrivateKey(rawRepresentation: privateKey)
        let peer = try P256.KeyAgreement.PublicKey(compressedRepresentation: peerKey)
        let secret = try own.sharedSecretFromKeyAgreement(with: peer)
        return secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                                              sharedInfo: Data(purpose.rawValue.utf8), outputByteCount: 32)
    }
}
