import Foundation
@testable import Nearby
import Testing

struct NearbyFrameTests {
    @Test func frameUsesNetworkByteOrderAndHandlesFragmentation() throws {
        let payload = Data(repeating: 0x41, count: 258)
        let wire = try NearbyFrame.encode(payload)
        #expect(Array(wire.prefix(4)) == [0, 0, 1, 2])
        var decoder = NearbyFrame.Decoder()
        var frames: [Data] = []
        for byte in wire {
            try decoder.receive(Data([byte])) { frames.append($0) }
        }
        try decoder.finish()
        #expect(frames == [payload])
    }

    @Test func coalescedFramesPreserveOrder() throws {
        let payloads = [Data([1]), Data([2, 3]), Data(repeating: 9, count: NearbyFrame.maximumPayload)]
        let wire = try payloads.map(NearbyFrame.encode).reduce(into: Data()) { $0.append($1) }
        var decoder = NearbyFrame.Decoder()
        var frames: [Data] = []
        try decoder.receive(wire) { frames.append($0) }
        try decoder.finish()
        #expect(frames == payloads)
    }

    @Test func rejectsInvalidLengthBeforeBufferingBody() {
        for header in [[0, 0, 0, 0] as [UInt8], [0, 16, 0, 1], [255, 255, 255, 255]] {
            var decoder = NearbyFrame.Decoder()
            #expect(throws: NearbyError.self) {
                try decoder.receive(Data(header)) { _ in Issue.record("Unexpected frame") }
            }
        }
        #expect(throws: NearbyError.self) { try NearbyFrame.encode(Data()) }
        #expect(throws: NearbyError.self) { try NearbyFrame.encode(Data(count: NearbyFrame.maximumPayload + 1)) }
    }

    @Test func truncatedHeaderAndBodyAreErrors() throws {
        for bytes: [UInt8] in [[0], [0, 0, 0, 3], [0, 0, 0, 3, 1, 2]] {
            var decoder = NearbyFrame.Decoder()
            try decoder.receive(Data(bytes)) { _ in Issue.record("Unexpected frame") }
            #expect(throws: NearbyError.self) { try decoder.finish() }
        }
    }
}
