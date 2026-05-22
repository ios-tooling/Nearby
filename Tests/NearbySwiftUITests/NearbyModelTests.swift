import Testing
@testable import NearbySwiftUI

@MainActor
struct NearbyModelTests {
    private func makeSession() -> NearbySession {
        NearbySession(configuration: NearbyConfiguration(
            serviceType: "nearby",
            peerDisplayName: "NearbyModelTests"
        ))
    }

    @Test func initReflectsCurrentInactiveSessionState() {
        let session = makeSession()
        let model = NearbyModel(session: session)

        #expect(!model.isActive)
        #expect(model.peers.isEmpty)
        #expect(model.log.isEmpty)
    }

    @Test func initMirrorsAutomaticFlagsFromTheGivenSession() {
        let session = makeSession()
        session.automaticallyConnectsDiscoveredPeers = false
        session.automaticallyReconnectsKnownPeers = false

        let model = NearbyModel(session: session)

        #expect(!model.automaticallyConnectsDiscoveredPeers)
        #expect(!model.automaticallyReconnectsKnownPeers)
    }

    @Test func togglingAutomaticConnectsOnModelWritesThroughToSession() {
        // Consumers bind these to SwiftUI toggles. The toggle must control
        // the underlying session, not just decorate the model.
        let session = makeSession()
        let model = NearbyModel(session: session)

        model.automaticallyConnectsDiscoveredPeers = false
        #expect(!session.automaticallyConnectsDiscoveredPeers)

        model.automaticallyConnectsDiscoveredPeers = true
        #expect(session.automaticallyConnectsDiscoveredPeers)
    }

    @Test func togglingReconnectKnownOnModelWritesThroughToSession() {
        let session = makeSession()
        let model = NearbyModel(session: session)

        model.automaticallyReconnectsKnownPeers = false
        #expect(!session.automaticallyReconnectsKnownPeers)
    }
}
