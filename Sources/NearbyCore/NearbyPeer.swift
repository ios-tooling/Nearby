import Foundation

public struct NearbyPeer: Identifiable, Hashable, Sendable {
    public struct ID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
        public var rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public var description: String { rawValue }
    }

    public enum State: Int, Codable, Comparable, CustomStringConvertible, Sendable {
        case unknown
        case discovered
        case invited
        case connecting
        case connected
        case provisioned
        case disconnected
        case offline

        public static func < (lhs: State, rhs: State) -> Bool {
            lhs.rawValue < rhs.rawValue
        }

        public var description: String {
            switch self {
            case .unknown: "Unknown"
            case .discovered: "Discovered"
            case .invited: "Invited"
            case .connecting: "Connecting"
            case .connected: "Connected"
            case .provisioned: "Provisioned"
            case .disconnected: "Disconnected"
            case .offline: "Offline"
            }
        }

        public var isConnected: Bool {
            switch self {
            case .connected, .provisioned: true
            default: false
            }
        }

        public var isConnectionAttemptInProgress: Bool {
            switch self {
            case .invited, .connecting, .connected, .provisioned: true
            default: false
            }
        }
    }

    public var id: ID
    public var displayName: String
    public var discoveryInfo: [String: String]
    public var provisionedInfo: [String: JSONValue]
    public var state: State
    public var lastConnectedAt: Date?
    public var disconnectedAt: Date?
    public var lastPingReceivedAt: Date?

    public init(
        id: ID,
        displayName: String,
        discoveryInfo: [String: String] = [:],
        provisionedInfo: [String: JSONValue] = [:],
        state: State = .unknown,
        lastConnectedAt: Date? = nil,
        disconnectedAt: Date? = nil,
        lastPingReceivedAt: Date? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.discoveryInfo = discoveryInfo
        self.provisionedInfo = provisionedInfo
        self.state = state
        self.lastConnectedAt = lastConnectedAt
        self.disconnectedAt = disconnectedAt
        self.lastPingReceivedAt = lastPingReceivedAt
    }
}
