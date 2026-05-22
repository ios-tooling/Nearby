import Foundation
import NearbyCore

enum NearbyPeerLifecycle {
    static func discoveryState(existingPeer: NearbyPeer?, activeSessionExists: Bool) -> NearbyPeer.State {
        if existingPeer?.state.isConnectionAttemptInProgress == true, activeSessionExists {
            return existingPeer?.state ?? .discovered
        }

        return .discovered
    }

    static func markDisconnected(_ peer: inout NearbyPeer, at date: Date) {
        peer.state = .disconnected
        peer.disconnectedAt = date
    }

    static func markAllKnownPeersOffline(_ peers: inout [NearbyPeer.ID: NearbyPeer], at date: Date) -> [NearbyPeer] {
        var changedPeers: [NearbyPeer] = []

        for (peerID, peer) in peers where peer.state != .offline {
            var updated = peer
            updated.state = .offline
            updated.disconnectedAt = date
            peers[peerID] = updated
            changedPeers.append(updated)
        }

        return changedPeers
    }
}
