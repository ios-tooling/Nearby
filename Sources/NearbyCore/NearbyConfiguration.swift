import Foundation

public struct NearbyConfiguration: Sendable {
    public enum InvitationPolicy: Sendable {
        case automatic
        case rejectAll
    }

    public struct PingPolicy: Sendable, Equatable {
        public var interval: Duration
        public var timeout: Duration?

        public init(interval: Duration = .seconds(3), timeout: Duration? = .seconds(10)) {
            self.interval = interval
            self.timeout = timeout
        }

        public static let withoutTimeout = PingPolicy(interval: .seconds(3), timeout: nil)
    }

    public var serviceType: String?
    public var peerDisplayName: String
    public var discoveryInfo: [String: String]
    public var invitationPolicy: InvitationPolicy
    public var pingPolicy: PingPolicy?
    public var automaticallyConnectsDiscoveredPeers: Bool
    public var automaticallyReconnectsKnownPeers: Bool

    public init(
        serviceType: String? = nil,
        peerDisplayName: String = ProcessInfo.processInfo.hostName,
        discoveryInfo: [String: String] = [:],
        invitationPolicy: InvitationPolicy = .automatic,
        pingPolicy: PingPolicy? = .init(),
        automaticallyConnectsDiscoveredPeers: Bool = true,
        automaticallyReconnectsKnownPeers: Bool = true
    ) {
        self.serviceType = serviceType
        self.peerDisplayName = peerDisplayName
        self.discoveryInfo = discoveryInfo
        self.invitationPolicy = invitationPolicy
        self.pingPolicy = pingPolicy
        self.automaticallyConnectsDiscoveredPeers = automaticallyConnectsDiscoveredPeers
        self.automaticallyReconnectsKnownPeers = automaticallyReconnectsKnownPeers
    }

    public static let `default` = NearbyConfiguration()
}

public extension NearbyConfiguration {
    func resolvedServiceType(bundle: Bundle = .main) throws -> String {
        let resolved: String

        if let serviceType, !serviceType.isEmpty {
            resolved = serviceType
        } else {
            guard let services = bundle.infoDictionary?["NSBonjourServices"] as? [String] else {
                throw NearbyError.missingBonjourServices
            }
            guard let tcpService = services.first(where: { $0.hasSuffix("._tcp") }) else {
                throw NearbyError.missingBonjourTCPService("")
            }
            resolved = String(tcpService.replacingOccurrences(of: "._tcp", with: "").dropFirst())
        }

        try validate(serviceType: resolved, bundle: bundle)
        return resolved
    }

    func validate(serviceType: String, bundle: Bundle = .main) throws {
        guard !serviceType.isEmpty, serviceType.count < 15 else {
            throw NearbyError.invalidServiceType(serviceType)
        }

        guard let services = bundle.infoDictionary?["NSBonjourServices"] as? [String] else {
            throw NearbyError.missingBonjourServices
        }

        let tcpID = "_\(serviceType)._tcp"
        let udpID = "_\(serviceType)._udp"

        guard services.contains(tcpID) else { throw NearbyError.missingBonjourTCPService(serviceType) }
        guard services.contains(udpID) else { throw NearbyError.missingBonjourUDPService(serviceType) }
    }
}
