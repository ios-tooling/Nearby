import Foundation

public enum NearbyError: Error, Equatable, LocalizedError, Sendable {
    case invalidServiceType(String)
    case missingBonjourServices
    case invalidSharedKey
    case missingBonjourTCPService(String)
    case missingBonjourUDPService(String)
    case failedToStartBrowsing(String)
    case failedToStartAdvertising(String)
    case connectionFailed(String)
    case failedToSendMessage(String)
    case peerNotConnected(NearbyPeer.ID)
    case unknownMessageKind(String)
    case malformedMessage(String)

    public var errorDescription: String? {
        switch self {
        case .invalidServiceType(let serviceType):
            "Invalid Bonjour service type: \(serviceType)"
        case .invalidSharedKey:
            "Supply a 32-byte random shared key on both devices before starting Nearby."
        case .missingBonjourServices:
            "The app is missing NSBonjourServices in its Info.plist."
        case .missingBonjourTCPService(let serviceType):
            "The app is missing _\(serviceType)._tcp in NSBonjourServices."
        case .missingBonjourUDPService(let serviceType):
            "The app is missing _\(serviceType)._udp in NSBonjourServices."
        case .failedToStartBrowsing(let reason):
            "Failed to start browsing: \(reason)"
        case .failedToStartAdvertising(let reason):
            "Failed to start advertising: \(reason)"
        case .connectionFailed(let reason):
            "Connection failed: \(reason)"
        case .failedToSendMessage(let reason):
            "Failed to send message: \(reason)"
        case .peerNotConnected(let id):
            "Peer is not connected: \(id)"
        case .unknownMessageKind(let kind):
            "Unknown message kind: \(kind)"
        case .malformedMessage(let reason):
            "Malformed message: \(reason)"
        }
    }
}
