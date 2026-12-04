import Foundation
import NearbyCore

/// A four-byte, unsigned, big-endian length followed by that many payload bytes.
enum NearbyFrame {
    static let maximumPayload = 1 << 20

    static func encode(_ data: Data) throws -> Data {
        guard (1...maximumPayload).contains(data.count) else {
            throw NearbyError.failedToSendMessage("Payload must contain 1...\(maximumPayload) bytes.")
        }
        var size = UInt32(data.count).bigEndian
        var frame = Data(capacity: 4 + data.count)
        withUnsafeBytes(of: &size) { frame.append(contentsOf: $0) }
        frame.append(data)
        return frame
    }

    struct Decoder {
        private var buffer = Data()
        private var payloadSize: Int?

        mutating func receive(_ bytes: Data, deliver: (Data) -> Void) throws {
            var remaining = bytes[...]
            while !remaining.isEmpty {
                let target = payloadSize ?? 4
                let count = min(remaining.count, target - buffer.count)
                buffer.append(contentsOf: remaining.prefix(count))
                remaining = remaining.dropFirst(count)
                guard buffer.count == target else { return }

                if payloadSize == nil {
                    let length = buffer.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                    guard length > 0, length <= UInt32(maximumPayload) else {
                        throw NearbyError.malformedMessage("Invalid frame length \(length).")
                    }
                    payloadSize = Int(length)
                } else {
                    deliver(buffer)
                    payloadSize = nil
                }
                buffer = Data()
            }
        }

        func finish() throws {
            guard buffer.isEmpty, payloadSize == nil else {
                throw NearbyError.malformedMessage("Connection closed during a frame.")
            }
        }
    }
}
