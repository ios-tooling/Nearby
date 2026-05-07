import Foundation
import MultipeerConnectivity
import NearbyCore

extension MCPeerID {
    var nearbyID: NearbyPeer.ID {
        NearbyPeer.ID(rawValue: displayName)
    }

    static func nearbyLocalPeerID(displayName: String) -> MCPeerID {
        let defaultsKey = "nearby.localPeerID.\(displayName)"

        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let peerID = try? NSKeyedUnarchiver.unarchivedObject(ofClass: MCPeerID.self, from: data) {
            return peerID
        }

        let peerID = MCPeerID(displayName: displayName)
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: peerID, requiringSecureCoding: false) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }

        return peerID
    }
}
