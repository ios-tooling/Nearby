import Testing
@testable import Nearby

struct NearbyConnectionRoleTests {
    @Test func automaticPeersElectExactlyOneInitiator() {
        #expect(NearbyConnectionRole.shouldInitiate(localID: "A", role: .automatic, remoteID: "B", remoteRole: .automatic))
        #expect(!NearbyConnectionRole.shouldInitiate(localID: "B", role: .automatic, remoteID: "A", remoteRole: .automatic))
        #expect(!NearbyConnectionRole.shouldInitiate(localID: "A", role: .automatic, remoteID: "A", remoteRole: .automatic))
    }

    @Test func singleRolePeersIgnoreUUIDOrder() {
        #expect(NearbyConnectionRole.shouldInitiate(localID: "B", role: .browser, remoteID: "A", remoteRole: .automatic))
        #expect(NearbyConnectionRole.shouldInitiate(localID: "B", role: .automatic, remoteID: "A", remoteRole: .advertiser))
        #expect(!NearbyConnectionRole.shouldInitiate(localID: "A", role: .advertiser, remoteID: "B", remoteRole: .automatic))
        #expect(!NearbyConnectionRole.shouldInitiate(localID: "A", role: .automatic, remoteID: "B", remoteRole: .browser))
    }
}
