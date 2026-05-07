import Foundation

public enum NearbyEvent: Sendable {
    case started
    case stopped
    case peerDiscovered(NearbyPeer)
    case peerLost(NearbyPeer)
    case peerInvited(NearbyPeer)
    case invitationReceived(from: NearbyPeer)
    case peerConnecting(NearbyPeer)
    case peerConnected(NearbyPeer)
    case peerDisconnected(NearbyPeer)
    case peerUpdated(NearbyPeer)
    case messageReceived(any NearbyMessage, from: NearbyPeer)
    case pingReceived(from: NearbyPeer)
    case error(NearbyError)
}
