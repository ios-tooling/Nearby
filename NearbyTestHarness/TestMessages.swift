import Foundation
import NearbySwiftUI

struct TestTextMessage: NearbyMessage, CustomStringConvertible {
    static let kind = "test.text"

    var text: String
    var sentAt: Date

    var description: String {
        "\(text) @ \(sentAt.formatted(date: .omitted, time: .standard))"
    }
}

struct TestCounterMessage: NearbyMessage, CustomStringConvertible {
    static let kind = "test.counter"

    var value: Int
    var sentAt: Date

    var description: String {
        "counter=\(value) @ \(sentAt.formatted(date: .omitted, time: .standard))"
    }
}
