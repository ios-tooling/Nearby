import Testing
@testable import Nearby

struct NearbyPeerTests {
    @Test func connectedStatesAreRecognized() {
        #expect(NearbyPeer.State.connected.isConnected)
        #expect(NearbyPeer.State.provisioned.isConnected)
        #expect(!NearbyPeer.State.discovered.isConnected)
        #expect(!NearbyPeer.State.disconnected.isConnected)
    }

    @Test func peerIDsAreStableRawValues() {
        let id = NearbyPeer.ID(rawValue: "Ben's Mac")
        let peer = NearbyPeer(id: id, displayName: "Ben's Mac")

        #expect(peer.id.rawValue == "Ben's Mac")
        #expect(peer.displayName == "Ben's Mac")
    }
}
