import Foundation
import Testing
@testable import Nearby

struct NearbyLogEntryTests {
    @Test func defaultsToInfoLevelAndCurrentDate() {
        let entry = NearbyLogEntry(message: "hello")

        #expect(entry.level == .info)
        #expect(entry.message == "hello")
        #expect(abs(entry.date.timeIntervalSinceNow) < 1)
    }

    @Test func eachEntryGetsUniqueIdentitySoListReconciliationStaysStable() {
        // NearbyLogView keys rows by id and scrolls to the latest; two
        // entries with the same message must remain distinguishable.
        let first = NearbyLogEntry(message: "duplicate")
        let second = NearbyLogEntry(message: "duplicate")

        #expect(first.id != second.id)
    }
}
