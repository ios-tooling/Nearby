import CryptoKit
import Foundation
import Testing
@testable import Nearby

struct NearbyPairingTests {
    private func store() throws -> NearbyPairingStorage {
        try NearbyPairingStorage(namespace: UUID().uuidString, backend: NearbyPairingMemoryBackend())
    }

    private func pair(_ issuer: NearbyPairing, _ responder: NearbyPairing,
                      issuerName: String = "Mac", responderName: String = "Phone") throws -> (String, String) {
        let invitation = try issuer.createInvitation(displayName: issuerName)
        let response = try responder.acceptInvitation(invitation, displayName: responderName)
        try issuer.confirmResponse(response)
        return (invitation, response)
    }

    @Test func approvalPinsTheReviewedIdentityAndBothEndsDeriveTheSameKeyAfterRestart() throws {
        let macStore = try store(), phoneStore = try store()
        let mac = NearbyPairing(storage: macStore), phone = NearbyPairing(storage: phoneStore)
        let invite = try mac.createInvitation(displayName: "Desk Mac")
        let reviewedMac = try NearbyPairing.inspectInvitation(invite)
        #expect(reviewedMac.id == (try mac.localID()))
        #expect(reviewedMac.displayName == "Desk Mac")
        let response = try phone.acceptInvitation(invite, displayName: "My phone")
        #expect(try phone.acceptInvitation(invite, displayName: "Renamed") == response)
        #expect(try mac.trustedPeers().isEmpty)
        #expect(try mac.sessionKey(for: phone.localID()) == nil)
        let reviewedPhone = try NearbyPairing.inspectResponse(response)
        #expect(try mac.confirmResponse(response) == reviewedPhone)
        #expect(try mac.trustedPeers() == [reviewedPhone])
        #expect(try phone.trustedPeers() == [reviewedMac])
        #expect(throws: NearbyPairingError.noPendingInvitation) { try mac.confirmResponse(response) }
        let macKey = try #require(try NearbyPairing(storage: macStore).sessionKey(for: reviewedPhone.id))
        let phoneKey = try #require(try NearbyPairing(storage: phoneStore).sessionKey(for: reviewedMac.id))
        #expect(macKey.count == 32)
        #expect(macKey == phoneKey)
    }

    @Test func separateSameNamePeersHaveDifferentKeysAndRotationDoesNotChangeOtherPairs() throws {
        let mac = try NearbyPairing(storage: store())
        let first = try NearbyPairing(storage: store()), second = try NearbyPairing(storage: store())
        let (oldInvitation, _) = try pair(mac, first)
        _ = try pair(mac, second)
        let firstID = try first.localID(), secondID = try second.localID()
        let oldKey = try #require(try mac.sessionKey(for: firstID)), secondKey = try #require(try mac.sessionKey(for: secondID))
        #expect(oldKey != secondKey)
        #expect(try mac.trustedPeers().map(\.displayName) == ["Phone", "Phone"])
        _ = try pair(mac, first, responderName: "Renamed")
        #expect(try mac.sessionKey(for: firstID) != oldKey)
        #expect(try mac.sessionKey(for: firstID) == first.sessionKey(for: mac.localID()))
        #expect(try mac.sessionKey(for: secondID) == secondKey)
        #expect(throws: NearbyPairingError.alreadyUsed) { try first.acceptInvitation(oldInvitation, displayName: "Phone") }
    }

    @Test func expiryReplacementRejectionAndRevocationPreventReplay() throws {
        let macStore = try store(), phoneStore = try store()
        let reference = Date()
        let mac = NearbyPairing(storage: macStore, clock: { reference })
        let phone = NearbyPairing(storage: phoneStore, clock: { reference })
        let old = try mac.createInvitation(displayName: "Mac")
        let oldResponse = try phone.acceptInvitation(old, displayName: "Phone")
        let rejected = try mac.createInvitation(displayName: "Mac")
        #expect(throws: NearbyPairingError.noPendingInvitation) { try mac.confirmResponse(oldResponse) }
        try phone.rejectInvitation(rejected)
        #expect(throws: NearbyPairingError.alreadyUsed) { try phone.acceptInvitation(rejected, displayName: "Phone") }
        let expired = NearbyPairing(storage: phoneStore, clock: { reference.addingTimeInterval(300) })
        #expect(throws: NearbyPairingError.expired) { try expired.acceptInvitation(old, displayName: "Phone") }
        let invite = try mac.createInvitation(displayName: "Mac")
        let reply = try phone.acceptInvitation(invite, displayName: "Phone")
        let lateMac = NearbyPairing(storage: macStore, clock: { reference.addingTimeInterval(300) })
        #expect(throws: NearbyPairingError.expired) { try lateMac.confirmResponse(reply) }
        try mac.rejectInvitation(invite)
        #expect(throws: NearbyPairingError.noPendingInvitation) { try mac.confirmResponse(reply) }
        let (used, _) = try pair(mac, phone)
        let macID = try mac.localID()
        #expect(try phone.sessionKey(for: macID) != nil)
        try NearbyPairing(storage: phoneStore).revoke(macID)
        #expect(try phone.sessionKey(for: macID) == nil)
        #expect(throws: NearbyPairingError.alreadyUsed) { try phone.acceptInvitation(used, displayName: "Phone") }
        #expect(try phone.trustedPeers().isEmpty)
        _ = try pair(mac, phone)
        #expect(try phone.sessionKey(for: macID) == mac.sessionKey(for: phone.localID()))
    }

    @Test func proofBindsBothIdentitiesNamesKeysNonceExpiryAndSecret() throws {
        let mac = try NearbyPairing(storage: store()), phone = try NearbyPairing(storage: store())
        let invite = try mac.createInvitation(displayName: "Mac")
        let offer = try NearbyPairingWire.invitation(invite)
        let response = try phone.acceptInvitation(invite, displayName: "Phone")
        let answer = try NearbyPairingWire.response(response)
        let freshKey = P256.KeyAgreement.PrivateKey().publicKey.compressedRepresentation
        let changedID = NearbyPairingIdentity(peer: .init(id: UUID(), displayName: "Phone"), publicKey: answer.responder.publicKey)
        let changedName = NearbyPairingIdentity(peer: .init(id: answer.responder.peer.id, displayName: "X"), publicKey: answer.responder.publicKey)
        let changedKey = NearbyPairingIdentity(peer: answer.responder.peer, publicKey: freshKey)
        for id in [changedID, changedName, changedKey] {
            let altered = NearbyPairingResponse(invitationID: answer.invitationID, responder: id, nonce: answer.nonce, proof: answer.proof)
            #expect(throws: NearbyPairingError.authenticationFailed) {
                try mac.confirmResponse(NearbyPairingWire.encode(altered, prefix: NearbyPairingWire.responsePrefix))
            }
        }
        let alteredNonce = NearbyPairingResponse(invitationID: answer.invitationID, responder: answer.responder, nonce: UUID(), proof: answer.proof)
        let alteredProof = NearbyPairingResponse(invitationID: answer.invitationID, responder: answer.responder, nonce: answer.nonce, proof: Data(repeating: 0, count: 32))
        for altered in [alteredNonce, alteredProof] {
            #expect(throws: NearbyPairingError.authenticationFailed) {
                try mac.confirmResponse(NearbyPairingWire.encode(altered, prefix: NearbyPairingWire.responsePrefix))
            }
        }
        let impostor = NearbyPairingIdentity(peer: .init(id: UUID(), displayName: "Mac"), publicKey: offer.issuer.publicKey)
        let renamed = NearbyPairingIdentity(peer: .init(id: offer.issuer.peer.id, displayName: "X"), publicKey: offer.issuer.publicKey)
        let rekeyed = NearbyPairingIdentity(peer: offer.issuer.peer, publicKey: freshKey)
        let changes = [
            NearbyPairingInvitation(id: offer.id, issuer: impostor, expires: offer.expires, secret: offer.secret),
            NearbyPairingInvitation(id: offer.id, issuer: renamed, expires: offer.expires, secret: offer.secret),
            NearbyPairingInvitation(id: offer.id, issuer: rekeyed, expires: offer.expires, secret: offer.secret),
            NearbyPairingInvitation(id: offer.id, issuer: offer.issuer, expires: offer.expires - 1, secret: offer.secret),
            NearbyPairingInvitation(id: offer.id, issuer: offer.issuer, expires: offer.expires, secret: Data(repeating: 1, count: 32))
        ]
        for changed in changes {
            let other = try NearbyPairing(storage: store())
            let code = try NearbyPairingWire.encode(changed, prefix: NearbyPairingWire.invitePrefix)
            let forged = try other.acceptInvitation(code, displayName: "Other")
            #expect(throws: NearbyPairingError.authenticationFailed) { try mac.confirmResponse(forged) }
        }
        #expect(try mac.trustedPeers().isEmpty)
        #expect(try mac.confirmResponse(response).id == phone.localID())
    }

    @Test func changedInstallationKeyNeedsRevocationOnEitherEnrollmentRole() throws {
        let mac = try NearbyPairing(storage: store()), phone = try NearbyPairing(storage: store())
        _ = try pair(mac, phone)
        let replacedStore = try store()
        let phoneID = try phone.localID()
        try replacedStore.transaction { state in state = NearbyPairingState(id: phoneID, privateKey: state.privateKey) }
        let replacement = NearbyPairing(storage: replacedStore)
        let offer = try replacement.createInvitation(displayName: "Phone")
        #expect(throws: NearbyPairingError.identityChanged) { try mac.acceptInvitation(offer, displayName: "Mac") }
        let renewed = try mac.createInvitation(displayName: "Mac")
        let response = try replacement.acceptInvitation(renewed, displayName: "Phone")
        #expect(throws: NearbyPairingError.identityChanged) { try mac.confirmResponse(response) }
        try mac.revoke(phoneID)
        #expect(throws: NearbyPairingError.noPendingInvitation) { try mac.confirmResponse(response) }
        _ = try pair(mac, replacement)
        #expect(try mac.sessionKey(for: phoneID) == replacement.sessionKey(for: mac.localID()))
    }

    @Test func competingConfirmationsOnlyEnrollOneRespondent() async throws {
        let macStore = try store(), mac = NearbyPairing(storage: macStore)
        let invite = try mac.createInvitation(displayName: "Mac")
        let phones = try (0..<8).map { _ in try NearbyPairing(storage: store()) }
        let responses = try phones.map { try $0.acceptInvitation(invite, displayName: "Phone") }
        let successes = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
            for response in responses {
                group.addTask { (try? NearbyPairing(storage: macStore).confirmResponse(response)) != nil }
            }
            var count = 0
            for await success in group where success { count += 1 }
            return count
        }
        #expect(successes == 1)
        #expect(try mac.trustedPeers().count == 1)
    }

    @Test func malformedAndSelfInvitationsFailBeforeTrustChanges() throws {
        let mac = try NearbyPairing(storage: store())
        #expect(throws: NearbyPairingError.invalidName) { try mac.createInvitation(displayName: " \n ") }
        #expect(throws: NearbyPairingError.invalidName) { try mac.createInvitation(displayName: String(repeating: "é", count: 65)) }
        let invite = try mac.createInvitation(displayName: "Mac")
        #expect(throws: NearbyPairingError.selfPairing) { try mac.acceptInvitation(invite, displayName: "Mac") }
        for bad in ["", invite + "!", String(repeating: "A", count: 4097)] {
            #expect(throws: NearbyPairingError.invalidCode) { try mac.acceptInvitation(bad, displayName: "Mac") }
        }
        #expect(throws: NearbyPairingError.invalidCode) { try mac.confirmResponse(invite) }
        let invalid = NearbyPairingIdentity(peer: .init(id: UUID(), displayName: "Phone"), publicKey: Data(repeating: 0, count: 33))
        let malformed = NearbyPairingInvitation(id: UUID(), issuer: invalid, expires: 1, secret: Data())
        let token = try NearbyPairingWire.encode(malformed, prefix: NearbyPairingWire.invitePrefix)
        #expect(throws: NearbyPairingError.invalidCode) { try mac.acceptInvitation(token, displayName: "Mac") }
        #expect(try mac.trustedPeers().isEmpty)
    }
}
