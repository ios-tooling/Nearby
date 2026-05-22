import Foundation
import Testing
@testable import Nearby

struct NearbyConfigurationTests {
    @Test func automaticConnectionOptionsDefaultToEnabled() {
        let configuration = NearbyConfiguration()

        #expect(configuration.automaticallyConnectsDiscoveredPeers)
        #expect(configuration.automaticallyReconnectsKnownPeers)
    }

    @Test func automaticConnectionOptionsCanBeDisabled() {
        let configuration = NearbyConfiguration(
            automaticallyConnectsDiscoveredPeers: false,
            automaticallyReconnectsKnownPeers: false
        )

        #expect(!configuration.automaticallyConnectsDiscoveredPeers)
        #expect(!configuration.automaticallyReconnectsKnownPeers)
    }

    @Test func resolvesExplicitServiceTypeWhenInfoPlistContainsTCPAndUDPEntries() throws {
        let bundle = try makeBundle(services: ["_nearby._tcp", "_nearby._udp"])
        let configuration = NearbyConfiguration(serviceType: "nearby")

        #expect(try configuration.resolvedServiceType(bundle: bundle) == "nearby")
    }

    @Test func derivesServiceTypeFromFirstTCPBonjourService() throws {
        let bundle = try makeBundle(services: ["_nearby._tcp", "_nearby._udp"])
        let configuration = NearbyConfiguration()

        #expect(try configuration.resolvedServiceType(bundle: bundle) == "nearby")
    }

    @Test func rejectsMissingBonjourServices() throws {
        let bundle = try makeBundle(services: nil)

        #expect(throws: NearbyError.missingBonjourServices) {
            _ = try NearbyConfiguration(serviceType: "nearby").resolvedServiceType(bundle: bundle)
        }
    }

    @Test func rejectsMissingUDPBonjourService() throws {
        let bundle = try makeBundle(services: ["_nearby._tcp"])

        #expect(throws: NearbyError.missingBonjourUDPService("nearby")) {
            try NearbyConfiguration().validate(serviceType: "nearby", bundle: bundle)
        }
    }

    @Test func rejectsInvalidServiceTypesBeforeCheckingBonjourEntries() throws {
        let bundle = try makeBundle(services: ["_nearby._tcp", "_nearby._udp"])

        #expect(throws: NearbyError.invalidServiceType("")) {
            try NearbyConfiguration().validate(serviceType: "", bundle: bundle)
        }
        #expect(throws: NearbyError.invalidServiceType("123456789012345")) {
            try NearbyConfiguration().validate(serviceType: "123456789012345", bundle: bundle)
        }
    }

    private func makeBundle(services: [String]?) throws -> Bundle {
        let bundleURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("bundle")
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)

        var info: [String: Any] = ["CFBundleIdentifier": "nearby.tests.\(UUID().uuidString)"]
        if let services {
            info["NSBonjourServices"] = services
        }

        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: bundleURL.appendingPathComponent("Info.plist"))

        return try #require(Bundle(url: bundleURL))
    }
}
