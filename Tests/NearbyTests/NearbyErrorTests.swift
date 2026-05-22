import Testing
@testable import Nearby

struct NearbyErrorTests {
    @Test func descriptionsIncludeActionableContext() {
        #expect(NearbyError.invalidServiceType("nearby-service").errorDescription == "Invalid Bonjour service type: nearby-service")
        #expect(NearbyError.missingBonjourServices.errorDescription == "The app is missing NSBonjourServices in its Info.plist.")
        #expect(NearbyError.missingBonjourTCPService("nearby").errorDescription == "The app is missing _nearby._tcp in NSBonjourServices.")
        #expect(NearbyError.missingBonjourUDPService("nearby").errorDescription == "The app is missing _nearby._udp in NSBonjourServices.")
        #expect(NearbyError.peerNotConnected(.init(rawValue: "peer")).errorDescription == "Peer is not connected: peer")
        #expect(NearbyError.unknownMessageKind("kind").errorDescription == "Unknown message kind: kind")
    }
}
