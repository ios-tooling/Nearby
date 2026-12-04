import Foundation
import Network
import Testing
@testable import Nearby

struct NearbyTLSTests {
    @Test(arguments: [nil, Data(), Data(repeating: 7, count: 31), Data(repeating: 7, count: 33)])
    func refusesMissingOrInvalidKey(key: Data?) {
        #expect(throws: NearbyError.invalidSharedKey) {
            _ = try NearbyTLS.parameters(for: .init(sharedKey: key))
        }
    }

    @Test func parametersUseTLSAndPreservePeerToPeerSetting() throws {
        let config = NearbyConfiguration(includePeerToPeer: true, sharedKey: Data(repeating: 7, count: 32))
        let parameters = try NearbyTLS.parameters(for: config)
        #expect(parameters.includePeerToPeer)
        #expect(parameters.defaultProtocolStack.applicationProtocols.contains { $0 is NWProtocolTLS.Options })
    }
}
