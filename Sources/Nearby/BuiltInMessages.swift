import NearbyCore

struct PingMessage: NearbyMessage {
    static let kind = "nearby.ping"
}

struct ProvisionMessage: NearbyMessage {
    static let kind = "nearby.provision"

    var info: [String: JSONValue]
}
