import Foundation
import Network
@testable import Nearby
import Testing

struct NearbyAdvertisementTests {
    @Test func roundTripsMetadataAcrossTXTStrings() throws {
        let ad = NearbyAdvertisement(id: UUID().uuidString, displayName: "📱", info: [
            "name": String(repeating: "à", count: 190), "NaMe": "🐈", "v": "user data"
        ], role: "automatic")
        let record = try ad.record()
        #expect(record.count > 2)
        #expect(NearbyAdvertisement.read(NWTXTRecord(record.data)) == ad)
    }

    @Test func rejectsIncompleteAndIncompatibleRecords() throws {
        let ad = NearbyAdvertisement(id: UUID().uuidString, displayName: "Nearby", info: [:], role: "advertiser")
        var record = try ad.record()
        record["v"] = "2"
        #expect(NearbyAdvertisement.read(record) == nil)
        record["v"] = "1"
        _ = record.removeEntry(key: "p0")
        #expect(NearbyAdvertisement.read(record) == nil)
    }

    @Test func oversizeRecordFailsBeforePublication() {
        let ad = NearbyAdvertisement(id: UUID().uuidString, displayName: "Nearby",
                                     info: ["large": String(repeating: "a", count: 1300)], role: "automatic")
        #expect(throws: NearbyError.self) { try ad.record() }
    }
}
