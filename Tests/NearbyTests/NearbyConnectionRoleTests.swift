import Testing
@testable import Nearby

struct NearbyConnectionRoleTests {
    @Test func lowerDisplayNameInitiatesConnection() {
        #expect(NearbyConnectionRole.shouldInvite(localDisplayName: "Device", remoteDisplayName: "Simulator"))
        #expect(!NearbyConnectionRole.shouldInvite(localDisplayName: "Simulator", remoteDisplayName: "Device"))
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
