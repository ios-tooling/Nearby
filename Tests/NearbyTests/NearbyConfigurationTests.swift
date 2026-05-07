import Testing
@testable import Nearby

struct NearbyConfigurationTests {
    @Test func automaticConnectionOptionsDefaultToEnabled() {
        let configuration = NearbyConfiguration()

        #expect(configuration.automaticallyConnectsDiscoveredPeers)
        #expect(configuration.automaticallyReconnectsKnownPeers)
    }

    @Test func automaticConnectionOptionsCanBeDisabled() {
        let configuration = NearbyConfiguration(
            automaticallyConnectsDiscoveredPeers: false,
            automaticallyReconnectsKnownPeers: false
        )

        #expect(!configuration.automaticallyConnectsDiscoveredPeers)
        #expect(!configuration.automaticallyReconnectsKnownPeers)
    }
}
