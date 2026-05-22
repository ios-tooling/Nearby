import Testing
@testable import Nearby

struct NearbyConnectionRoleTests {
    @Test func lowerDisplayNameInitiatesConnection() {
        #expect(NearbyConnectionRole.shouldInvite(localDisplayName: "Device", remoteDisplayName: "Simulator"))
        #expect(!NearbyConnectionRole.shouldInvite(localDisplayName: "Simulator", remoteDisplayName: "Device"))
    }

    @Test func caseVariantsHaveDeterministicWinner() {
        #expect(NearbyConnectionRole.shouldInvite(localDisplayName: "device 2", remoteDisplayName: "Device 2"))
        #expect(!NearbyConnectionRole.shouldInvite(localDisplayName: "Device 2", remoteDisplayName: "device 2"))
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
