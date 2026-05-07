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
}

private extension NearbyMessageRegistry {
    static func withRegistered<Message: NearbyMessage>(_ type: Message.Type) -> NearbyMessageRegistry {
        var registry = NearbyMessageRegistry()
        registry.register(type)
        return registry
    }
}
