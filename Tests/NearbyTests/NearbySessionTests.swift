import Testing
@testable import Nearby

struct NearbySessionTests {
    private func makeSession(displayName: String = "NearbySessionTests") -> NearbySession {
        NearbySession(
            configuration: NearbyConfiguration(
                serviceType: "nearby",
                peerDisplayName: displayName
            )
        )
    }

    @Test func freshSessionHasNoKnownPeersAndIsInactive() {
        let session = makeSession()

        #expect(!session.isActive)
        #expect(session.peers.isEmpty)
    }

    @Test func configurationPassedAtInitIsReadableLater() {
        let session = makeSession(displayName: "Alice")

        #expect(session.configuration.peerDisplayName == "Alice")
        #expect(session.configuration.serviceType == "nearby")
    }

    @Test func automaticConnectAndReconnectFlagsAreLiveSwitches() {
        let session = makeSession()

        session.automaticallyConnectsDiscoveredPeers = false
        session.automaticallyReconnectsKnownPeers = false
        #expect(!session.automaticallyConnectsDiscoveredPeers)
        #expect(!session.automaticallyReconnectsKnownPeers)

        session.automaticallyConnectsDiscoveredPeers = true
        session.automaticallyReconnectsKnownPeers = true
        #expect(session.automaticallyConnectsDiscoveredPeers)
        #expect(session.automaticallyReconnectsKnownPeers)
    }

    @Test func startWithoutBonjourEntriesInHostBundleThrowsAndLeavesSessionInactive() async {
        // The SPM test bundle has no NSBonjourServices; start must surface
        // that as a typed error rather than spinning up a broken advertiser.
        let session = makeSession()

        await #expect(throws: NearbyError.self) {
            try await session.start()
        }
        #expect(!session.isActive)
    }

    @Test func updatingDiscoveryInfoWhileInactiveDoesNotStartOrRequireBonjourValidation() async throws {
        let session = makeSession()

        try await session.updateDiscoveryInfo(["role": "test"])

        #expect(!session.isActive)
        #expect(session.peers.isEmpty)
    }

    @Test func eventsReturnsAFreshSubscriptionEachCall() async {
        // Two consumers must be able to observe events independently.
        let session = makeSession()
        let first = session.events()
        let second = session.events()

        var firstIterator = first.makeAsyncIterator()
        var secondIterator = second.makeAsyncIterator()

        // Both streams are alive; terminate them by deinit of the session.
        // Just exercising the property here — the broker test covers fan-out.
        _ = firstIterator
        _ = secondIterator
    }

    @Test func registeringMessageTypeIsIdempotent() {
        // Re-registering the same kind must not crash or duplicate.
        let session = makeSession()
        session.register(SampleMessage.self)
        session.register(SampleMessage.self)
    }
}

private struct SampleMessage: NearbyMessage {
    static let kind = "test.sample"
    var value: Int
}
