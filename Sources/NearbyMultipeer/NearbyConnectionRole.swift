import Foundation
import MultipeerConnectivity

enum NearbyConnectionRole {
    static func shouldInvite(local: MCPeerID, remote: MCPeerID) -> Bool {
        switch local.displayName.localizedStandardCompare(remote.displayName) {
        case .orderedAscending:
            true
        case .orderedDescending:
            false
        case .orderedSame:
            // Same display name (e.g. two devices both named "iPhone"):
            // MCPeerID.hash is stable per-peer within a conversation, so
            // both sides arrive at opposite answers.
            local.hash < remote.hash
        }
    }
}
