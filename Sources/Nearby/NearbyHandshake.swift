import Foundation
import NearbyCore

/// The initiator sends the first frame. An accepted invitation is acknowledged by
/// the listener's hello. Only subsequent frames contain application envelopes.
struct NearbyHello: Codable {
    private static let maximumBytes = 16 * 1024
    let version: Int
    let id: String
    let displayName: String
    let role: NearbyConfiguration.Role
    let discoveryInfo: [String: String]

    init(id: String, configuration: NearbyConfiguration, discoveryInfo: [String: String]) {
        version = 1
        self.id = id
        displayName = configuration.peerDisplayName
        role = configuration.role
        self.discoveryInfo = discoveryInfo
    }

    func encoded() throws -> Data {
        let data = try JSONEncoder().encode(self)
        try Self.validateSize(data)
        guard !displayName.isEmpty else { throw NearbyError.malformedMessage("Missing peer display name.") }
        return data
    }

    static func decode(_ data: Data) throws -> Self {
        try validateSize(data)
        let hello = try JSONDecoder().decode(Self.self, from: data)
        guard hello.version == 1, UUID(uuidString: hello.id)?.uuidString == hello.id,
              !hello.displayName.isEmpty else {
            throw NearbyError.malformedMessage("Invalid peer hello or unsupported protocol version.")
        }
        return hello
    }

    private static func validateSize(_ data: Data) throws {
        guard data.count <= maximumBytes else { throw NearbyError.malformedMessage("Peer hello is too large.") }
    }
}
