import MultipeerConnectivity
import Testing
@testable import Nearby

struct NearbyConnectionRoleTests {
    @Test func lowerDisplayNameInitiatesConnection() {
        let device = MCPeerID(displayName: "Device")
        let simulator = MCPeerID(displayName: "Simulator")

        #expect(NearbyConnectionRole.shouldInvite(local: device, remote: simulator))
        #expect(!NearbyConnectionRole.shouldInvite(local: simulator, remote: device))
    }

    @Test func caseVariantsHaveDeterministicWinner() {
        let lower = MCPeerID(displayName: "device 2")
        let upper = MCPeerID(displayName: "Device 2")

        #expect(NearbyConnectionRole.shouldInvite(local: lower, remote: upper))
        #expect(!NearbyConnectionRole.shouldInvite(local: upper, remote: lower))
    }

    @Test func identicalDisplayNamesProduceOppositeAnswersOnEachSide() {
        let a = MCPeerID(displayName: "iPhone")
        let b = MCPeerID(displayName: "iPhone")

        let aInvitesB = NearbyConnectionRole.shouldInvite(local: a, remote: b)
        let bInvitesA = NearbyConnectionRole.shouldInvite(local: b, remote: a)

        #expect(aInvitesB != bInvitesA)
    }

    @Test func activeConnectionStatesAreRecognized() {
        #expect(NearbyPeer.State.invited.isConnectionAttemptInProgress)
        #expect(NearbyPeer.State.connecting.isConnectionAttemptInProgress)
        #expect(NearbyPeer.State.connected.isConnectionAttemptInProgress)
        #expect(NearbyPeer.State.provisioned.isConnectionAttemptInProgress)
        #expect(!NearbyPeer.State.discovered.isConnectionAttemptInProgress)
        #expect(!NearbyPeer.State.disconnected.isConnectionAttemptInProgress)
    }
}
