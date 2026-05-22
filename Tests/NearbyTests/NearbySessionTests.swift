import Testing
@testable import Nearby

struct NearbySessionTests {
    @Test func updatingDiscoveryInfoWhileInactiveDoesNotStartOrRequireBonjourValidation() async throws {
        let session = NearbySession(
            configuration: NearbyConfiguration(
                serviceType: "nearby",
                peerDisplayName: "NearbySessionTests"
            )
        )

        try await session.updateDiscoveryInfo(["role": "test"])

        #expect(!session.isActive)
        #expect(session.peers.isEmpty)
    }
}
