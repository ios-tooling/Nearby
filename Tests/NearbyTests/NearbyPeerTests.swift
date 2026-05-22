import Testing
@testable import Nearby

struct NearbyPeerTests {
    @Test func connectedStatesAreRecognized() {
        #expect(NearbyPeer.State.connected.isConnected)
        #expect(NearbyPeer.State.provisioned.isConnected)
        #expect(!NearbyPeer.State.unknown.isConnected)
        #expect(!NearbyPeer.State.discovered.isConnected)
        #expect(!NearbyPeer.State.disconnected.isConnected)
        #expect(!NearbyPeer.State.offline.isConnected)
    }

    @Test func stateDescriptionsAreUserReadable() {
        #expect(NearbyPeer.State.unknown.description == "Unknown")
        #expect(NearbyPeer.State.discovered.description == "Discovered")
        #expect(NearbyPeer.State.invited.description == "Invited")
        #expect(NearbyPeer.State.connecting.description == "Connecting")
        #expect(NearbyPeer.State.connected.description == "Connected")
        #expect(NearbyPeer.State.provisioned.description == "Provisioned")
        #expect(NearbyPeer.State.disconnected.description == "Disconnected")
        #expect(NearbyPeer.State.offline.description == "Offline")
    }

    @Test func stateOrderingReflectsLifecycleProgression() {
        #expect(NearbyPeer.State.unknown < .discovered)
        #expect(NearbyPeer.State.discovered < .invited)
        #expect(NearbyPeer.State.invited < .connecting)
        #expect(NearbyPeer.State.connecting < .connected)
        #expect(NearbyPeer.State.connected < .provisioned)
        #expect(NearbyPeer.State.provisioned < .disconnected)
        #expect(NearbyPeer.State.disconnected < .offline)
    }

    @Test func peerIDsAreStableRawValues() {
        let id = NearbyPeer.ID(rawValue: "Ben's Mac")
        let peer = NearbyPeer(id: id, displayName: "Ben's Mac")

        #expect(peer.id.rawValue == "Ben's Mac")
        #expect(peer.displayName == "Ben's Mac")
    }
}
