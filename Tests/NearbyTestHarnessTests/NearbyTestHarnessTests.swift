import Foundation
import Testing
@testable import Nearby

struct NearbyTestHarnessTests {
    struct TestMessage: NearbyMessage, Equatable {
        static let kind = "test.message"

        var color = "red"
        var count = 4
    }

    @Test func testNearbyMessages() throws {
        var registry = NearbyMessageRegistry()
        registry.register(TestMessage.self)

        let message = TestMessage()
        let data = try Data(nearbyMessage: message)
        let decoded = try registry.decode(data) as? TestMessage

        #expect(decoded == message)
    }
}
