import Foundation
import Testing
@testable import Nearby

struct NearbyPeerLifecycleTests {
    @Test func discoveryKeepsInProgressStateWhenSessionStillExists() {
        let peer = NearbyPeer(id: .init(rawValue: "peer"), displayName: "Peer", state: .provisioned)

        let state = NearbyPeerLifecycle.discoveryState(existingPeer: peer, activeSessionExists: true)

        #expect(state == .provisioned)
    }

    @Test func discoveryResetsStaleInProgressStateWhenSessionIsGone() {
        let peer = NearbyPeer(id: .init(rawValue: "peer"), displayName: "Peer", state: .connecting)

        let state = NearbyPeerLifecycle.discoveryState(existingPeer: peer, activeSessionExists: false)

        #expect(state == .discovered)
    }

    @Test func stopMarksEveryKnownPeerOffline() {
        let date = Date(timeIntervalSince1970: 1_234)
        let offlinePeer = NearbyPeer(id: .init(rawValue: "offline"), displayName: "Offline", state: .offline)
        var peers: [NearbyPeer.ID: NearbyPeer] = [
            .init(rawValue: "discovered"): NearbyPeer(id: .init(rawValue: "discovered"), displayName: "Discovered", state: .discovered),
            .init(rawValue: "connected"): NearbyPeer(id: .init(rawValue: "connected"), displayName: "Connected", state: .connected),
            offlinePeer.id: offlinePeer
        ]

        let changedPeers = NearbyPeerLifecycle.markAllKnownPeersOffline(&peers, at: date)

        #expect(changedPeers.map(\.id).sorted { $0.rawValue < $1.rawValue } == [
            .init(rawValue: "connected"),
            .init(rawValue: "discovered")
        ])
        #expect(peers.values.allSatisfy { $0.state == .offline })
        #expect(peers[.init(rawValue: "connected")]?.disconnectedAt == date)
        #expect(peers[offlinePeer.id]?.disconnectedAt == nil)
    }

    @Test func disconnectTransitionRecordsTimestamp() {
        let date = Date(timeIntervalSince1970: 2_468)
        var peer = NearbyPeer(id: .init(rawValue: "peer"), displayName: "Peer", state: .connected)

        NearbyPeerLifecycle.markDisconnected(&peer, at: date)

        #expect(peer.state == .disconnected)
        #expect(peer.disconnectedAt == date)
    }
}
