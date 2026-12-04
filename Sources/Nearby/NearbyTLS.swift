import Foundation
import NearbyCore
import Network
import Security

enum NearbyTLS {
    // Apple's Network.framework PSK sample uses this TLS 1.2 suite.
    // Verify the negotiated suite before delivering any connection to the session.
    private static let suiteID = UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256)

    static func parameters(for configuration: NearbyConfiguration) throws -> NWParameters {
        guard let key = configuration.sharedKey, key.count == 32 else {
            throw NearbyError.invalidSharedKey
        }
        guard let suite = tls_ciphersuite_t(rawValue: suiteID) else {
            throw NearbyError.connectionFailed("The TLS pre-shared key cipher suite is unavailable.")
        }
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let secret = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("Nearby-v1".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(options, suite)
        sec_protocol_options_add_pre_shared_key(options, secret as __DispatchData, identity as __DispatchData)
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        parameters.includePeerToPeer = configuration.includePeerToPeer
        return parameters
    }

    static func authenticated(_ connection: NWConnection) -> Bool {
        guard let tls = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else {
            return false
        }
        return sec_protocol_metadata_get_negotiated_tls_ciphersuite(tls.securityProtocolMetadata).rawValue == suiteID
    }
}
