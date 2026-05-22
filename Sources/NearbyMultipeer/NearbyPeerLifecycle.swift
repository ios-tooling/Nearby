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

        for peerID in peers.keys {
            guard var peer = peers[peerID], peer.state != .offline else { continue }

            peer.state = .offline
            peer.disconnectedAt = date
            peers[peerID] = peer
            changedPeers.append(peer)
        }

        return changedPeers
    }
}
