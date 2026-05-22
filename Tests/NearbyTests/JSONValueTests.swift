import Foundation
import Testing
@testable import Nearby

struct JSONValueTests {
    @Test func decodesMixedJSONValues() throws {
        let data = """
        {
          "name": "Nearby",
          "count": 2,
          "enabled": true,
          "details": { "state": "ready" },
          "items": ["one", 1, false, null],
          "empty": null
        }
        """.data(using: .utf8)!

        let values = try JSONDecoder().decode([String: JSONValue].self, from: data)

        #expect(values["name"] == .string("Nearby"))
        #expect(values["count"] == .number(2))
        #expect(values["enabled"] == .bool(true))
        #expect(values["details"] == .object(["state": .string("ready")]))
        #expect(values["items"] == .array([.string("one"), .number(1), .bool(false), .null]))
        #expect(values["empty"] == .null)
    }

    @Test func encodesAndDecodesNestedValues() throws {
        let value = JSONValue.object([
            "device": .string("Simulator"),
            "tags": .array([.string("test"), .string("local")]),
            "metrics": .object([
                "latency": .number(12.5),
                "healthy": .bool(true)
            ])
        ])

        let data = try JSONEncoder().encode(value)
        let decoded = try JSONDecoder().decode(JSONValue.self, from: data)

        #expect(decoded == value)
    }

    @Test func stringValuesOnlyReturnsStrings() {
        let values: [String: JSONValue] = [
            "name": .string("Device"),
            "count": .number(1),
            "enabled": .bool(true),
            "status": .string("ready")
        ]

        #expect(values.stringValues == ["name": "Device", "status": "ready"])
    }
}
