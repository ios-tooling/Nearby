import Foundation
import Testing
@testable import Nearby

struct NearbyIdentityTests {
    @Test func installationIDsSurviveRelaunchAndDistinguishInstallations() throws {
        let firstSuite = UUID().uuidString
        let secondSuite = UUID().uuidString
        let first = try #require(UserDefaults(suiteName: firstSuite))
        let second = try #require(UserDefaults(suiteName: secondSuite))
        defer {
            first.removePersistentDomain(forName: firstSuite)
            second.removePersistentDomain(forName: secondSuite)
        }
        let id = NearbyIdentity.localID(defaults: first)
        let reopened = try #require(UserDefaults(suiteName: firstSuite))
        #expect(UUID(uuidString: id)?.uuidString == id)
        #expect(NearbyIdentity.localID(defaults: reopened) == id)
        #expect(NearbyIdentity.localID(defaults: second) != id)
    }
}
