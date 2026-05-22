import Foundation
import Testing
@testable import Nearby

struct NearbyMessageTests {
    struct TestMessage: NearbyMessage, Equatable {
        static let kind = "test.message"

        var color = "red"
        var count = 4
    }

    struct OtherMessage: NearbyMessage, Equatable {
        static let kind = "test.other"

        var enabled = true
    }

    @Test func encodesAndDecodesTypedMessage() throws {
        let message = TestMessage()
        let envelope = try NearbyMessageEnvelope.encode(message)
        let decoded = try NearbyMessageRegistry.withRegistered(TestMessage.self).decode(envelope) as? TestMessage

        #expect(envelope.version == NearbyMessageEnvelope.currentVersion)
        #expect(envelope.kind == TestMessage.kind)
        #expect(decoded == message)
    }

    @Test func decodesMessageFromData() throws {
        let data = try Data(nearbyMessage: TestMessage())
        let decoded = try NearbyMessageRegistry.withRegistered(TestMessage.self).decode(data) as? TestMessage

        #expect(decoded == TestMessage())
    }

    @Test func unknownKindThrowsTypedError() throws {
        let envelope = try NearbyMessageEnvelope.encode(OtherMessage())
        let registry = NearbyMessageRegistry.withRegistered(TestMessage.self)

        #expect(throws: NearbyError.unknownMessageKind(OtherMessage.kind)) {
            _ = try registry.decode(envelope)
        }
    }

    @Test func malformedDataThrowsTypedError() {
        let registry = NearbyMessageRegistry.withRegistered(TestMessage.self)

        #expect(throws: NearbyError.self) {
            _ = try registry.decode(Data([0, 1, 2, 3]))
        }
    }

    @Test func unsupportedEnvelopeVersionThrowsTypedError() throws {
        let envelope = NearbyMessageEnvelope(version: NearbyMessageEnvelope.currentVersion + 1, kind: TestMessage.kind, payload: Data())
        let registry = NearbyMessageRegistry.withRegistered(TestMessage.self)

        #expect(throws: NearbyError.malformedMessage("Unsupported envelope version \(envelope.version).")) {
            _ = try registry.decode(envelope)
        }
    }

    @Test func decodingAsWrongMessageTypeThrowsTypedError() throws {
        let envelope = try NearbyMessageEnvelope.encode(OtherMessage())

        #expect(throws: NearbyError.malformedMessage("Expected \(TestMessage.kind), received \(OtherMessage.kind).")) {
            _ = try NearbyMessageRegistry().decode(envelope, as: TestMessage.self)
        }
    }

    @Test func builtInPingMessageRoundTrips() throws {
        let data = try Data(nearbyMessage: PingMessage())
        var registry = NearbyMessageRegistry()
        registry.register(PingMessage.self)

        let decoded = try registry.decode(data) as? PingMessage

        #expect(decoded == PingMessage())
    }

    @Test func builtInProvisionMessageRoundTripsJSONInfo() throws {
        let message = ProvisionMessage(info: [
            "name": .string("Device"),
            "revision": .number(7),
            "ready": .bool(true)
        ])
        let data = try Data(nearbyMessage: message)
        var registry = NearbyMessageRegistry()
        registry.register(ProvisionMessage.self)

        let decoded = try registry.decode(data) as? ProvisionMessage

        #expect(decoded == message)
        #expect(decoded?.info.stringValues == ["name": "Device"])
    }
}

private extension NearbyMessageRegistry {
    static func withRegistered<Message: NearbyMessage>(_ type: Message.Type) -> NearbyMessageRegistry {
        var registry = NearbyMessageRegistry()
        registry.register(type)
        return registry
    }
}
