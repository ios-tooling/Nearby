import Foundation
import MultipeerConnectivity
import Testing
@testable import Nearby

struct MCPeerIDNearbyTests {
    @Test func peerIDMapsToNearbyIDUsingDisplayName() {
        let peerID = MCPeerID(displayName: "Device")

        #expect(peerID.nearbyID == NearbyPeer.ID(rawValue: "Device"))
    }

    @Test func localPeerIDIsStableForDisplayName() {
        let displayName = "NearbyTests-\(UUID().uuidString)"

        let first = MCPeerID.nearbyLocalPeerID(displayName: displayName)
        let second = MCPeerID.nearbyLocalPeerID(displayName: displayName)

        #expect(first.displayName == displayName)
        #expect(second.displayName == displayName)
        #expect(first == second)
    }
}
