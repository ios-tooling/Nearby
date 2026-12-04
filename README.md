# Nearby

Nearby is a small async-first Swift framework for discovering and messaging nearby devices with Bonjour and Network.framework over TLS/TCP. It provides a headless `Nearby` module for app logic and an optional `NearbySwiftUI` module for debug dashboards and simple app UI.

## Installation

Add this package to an app target and link:

- `Nearby` for the core async connectivity API.
- `NearbySwiftUI` when you want the bundled SwiftUI model and views.

## Info.plist

Declare the TCP service used for discovery and explain its purpose to the user. Keep the service type shorter than 15 characters. A sandboxed macOS app needs outgoing network access for browsing and connecting, and incoming access for advertising and accepting connections.

```xml
<key>NSLocalNetworkUsageDescription</key>
<string>Connect to devices you choose on your local network.</string>
<key>NSBonjourServices</key>
<array>
    <string>_nearby._tcp</string>
</array>
```

## Configure the connection

Provision the same cryptographically random 32-byte key on the two endpoints over a trusted channel. Supply a different key for each independently trusted pair. Every holder of a key can authenticate as a peer in that session. Protect persistent keys in Keychain. Device enrollment, key distribution, and revocation are responsibilities of the host app in this version.

For a service hosted on a Mac, use `.advertiser` there and `.browser` on the client. The default `.automatic` role does both. Set `automaticallyConnectsDiscoveredPeers` and `automaticallyReconnectsKnownPeers` to false to let the user select a discovered peer with `try await nearby.connect(to: peer)`. Opt into peer-to-peer Wi-Fi with `includePeerToPeer` when the application needs it.

In the examples, `pairKey` is the provisioned 32-byte `Data` value:

```swift
let nearby = NearbySession(
    configuration: NearbyConfiguration(serviceType: "nearby", sharedKey: pairKey)
)
```

If `serviceType` is omitted, `NearbyConfiguration` attempts to infer the first TCP service from `NSBonjourServices`.

## Async Usage

```swift
import Nearby

struct ColorMessage: NearbyMessage {
    static let kind = "color"

    var name: String
}

let nearby = NearbySession(
    configuration: NearbyConfiguration(serviceType: "nearby", sharedKey: pairKey)
)

nearby.register(ColorMessage.self)
let events = nearby.events()
try await nearby.start()

for await event in events {
    switch event {
    case .peerDiscovered(let peer):
        print("Discovered \(peer.displayName)")

    case .peerConnected(let peer):
        try await nearby.send(ColorMessage(name: "green"), to: peer)

    case .messageReceived(let message as ColorMessage, let peer):
        print("Received \(message.name) from \(peer.displayName)")

    case .error(let error):
        print(error.localizedDescription)

    default:
        break
    }
}
```

## SwiftUI Usage

```swift
import NearbySwiftUI
import SwiftUI

struct ContentView: View {
    @State private var nearby: NearbyModel

    init(pairKey: Data) {
        _nearby = State(initialValue: NearbyModel(session: NearbySession(
            configuration: .init(serviceType: "nearby", sharedKey: pairKey)
        )))
    }

    var body: some View {
        NearbyDebugDashboard(model: nearby)
            .task {
                try? await nearby.start()
            }
    }
}
```

`NearbyModel` observes the public `NearbySession.events()` stream and keeps `isActive`, `peers`, and `log` updated for SwiftUI.

## Migrating an existing app

Upgrade both endpoints together. The wire protocol, peer identifiers, and discovery records change with this transport. A legacy MultipeerConnectivity client and a Network.framework client cannot exchange messages. Applications that store peer IDs should rediscover peers. Existing typed messages, registration, broadcast, and asynchronous peer events continue to use the Nearby API.

Pass a shared key before starting a session. Connections use TLS 1.2 with the AES-128-GCM pre-shared-key cipher suite, and Nearby checks the negotiated suite before exchanging messages. This cipher suite does not provide forward secrecy. A compromised key can expose previously captured traffic, so use a temporary key for harness testing. Bonjour discovery metadata is public. Store private data in messages sent after connection. Each frame has a four-byte big-endian length and up to 1 MiB of payload, including envelope overhead. Split larger transfers into bounded messages in the application protocol.

The package targets iOS 17, macOS 14 and watchOS 10. watchOS limits low-level networking and Bonjour on physical watches to specific use cases. Check eligibility for your watch app. [Apple TN3135](https://developer.apple.com/documentation/technotes/tn3135-low-level-networking-on-watchos)

## Public API

The main public types are:

- `NearbySession`
- `NearbyConfiguration`
- `NearbyPeer`
- `NearbyEvent`
- `NearbyMessage`
- `NearbyMessageEnvelope`
- `NearbyMessageRegistry`
- `NearbyError`
- `NearbyModel` in `NearbySwiftUI`

The old `NearbyActor`, `NearbyDevice`, singleton UI wrappers, and external helper dependencies have been removed from the active package implementation.

## Messages

Messages are encoded in a versioned envelope:

```swift
public struct NearbyMessageEnvelope: Codable, Hashable, Sendable {
    public var version: Int
    public var kind: String
    public var payload: Data
}
```

Register each custom message type before decoding received messages:

```swift
nearby.register(ColorMessage.self)
```

## Testing

Run package tests with:

```sh
swift test
```

To exercise actual Bonjour discovery and a typed message round trip on a Mac with Local Network access, run:

```sh
NEARBY_BONJOUR_TEST=1 swift test --filter NearbyBonjourIntegrationTests
```

Build the macOS harness without local code signing requirements:

```sh
xcodebuild -scheme NearbyTestHarness -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

## Troubleshooting

- `missingBonjourServices`: add `NSBonjourServices` to the app Info.plist.
- `missingBonjourTCPService`: add `_<service>._tcp`.
- `invalidSharedKey`: set a 32-byte random key. Both devices need the same key.
- `invalidServiceType`: keep the service type non-empty and shorter than 15 characters.
- No peers appear: use the same service type on devices with distinct installation IDs. Two instances using the same preferences share an ID and filter each other from discovery.
