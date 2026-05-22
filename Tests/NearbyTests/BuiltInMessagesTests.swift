import Foundation
import Testing
@testable import Nearby

struct BuiltInMessagesTests {
    @Test func reservedKindsAreNamespacedSoUserMessagesCannotCollideAccidentally() {
        // Public NearbyMessage authors choosing arbitrary kind strings should
        // not pick these. If either constant changes, existing peers on the
        // network speaking the old kind will look like unknown messages.
        #expect(PingMessage.kind == "nearby.ping")
        #expect(ProvisionMessage.kind == "nearby.provision")
    }

    @Test func provisionMessageRoundTripsThroughEnvelopePreservingAllJSONValueShapes() throws {
        let original = ProvisionMessage(info: [
            "name": .string("Alice"),
            "active": .bool(true),
            "count": .number(42),
            "tags": .array([.string("a"), .string("b")]),
            "nested": .object(["k": .string("v")]),
            "absent": .null
        ])

        let data = try Data(nearbyMessage: original)
        let registry = NearbyMessageRegistry()
        registry.register(ProvisionMessage.self)
        let envelope = try NearbyMessageEnvelope.decode(from: data)
        let decoded = try registry.decode(envelope) as? ProvisionMessage

        #expect(decoded?.info == original.info)
    }

    @Test func pingMessageRoundTripsThroughEnvelope() throws {
        let data = try Data(nearbyMessage: PingMessage())
        let registry = NearbyMessageRegistry()
        registry.register(PingMessage.self)
        let envelope = try NearbyMessageEnvelope.decode(from: data)

        #expect(envelope.kind == PingMessage.kind)
        #expect(try registry.decode(envelope) is PingMessage)
    }
}
