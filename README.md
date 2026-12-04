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

## Pair two devices

Use trusted-peer sessions when a user selects a specific device to receive private messages. Each installation has a persistent identity. A trusted session accepts one enrolled peer. Choose the peer by its saved ID. Display names can be duplicated or changed.

1. On the Mac, create an invitation with `pairing.createInvitation(displayName:)` and give it to the intended iPhone over a trusted channel. The invitation contains a secret and expires after five minutes. Keep it out of logs and public Bonjour metadata.
2. On the iPhone, inspect the invitation with `NearbyPairing.inspectInvitation(_:)`, show the claimed name and ID, and ask the user to approve. Call `pairing.acceptInvitation(_:displayName:)` and return its response to the Mac over the trusted channel.
3. On the Mac, inspect the returned response with `NearbyPairing.inspectResponse(_:)`. After the user confirms the intended iPhone, call `pairing.confirmResponse(_:)`. The Mac can cancel its outstanding invitation with `pairing.rejectInvitation(_:)`.
4. On subsequent launches, read `try pairing.trustedPeers()` and construct a session for the selected peer. Use `.advertiser` on the Mac and `.browser` on the iPhone. Both endpoints must complete enrollment before application messages can pass.

```swift
let pairing = NearbyPairing()
let nearby = try NearbySession(
    configuration: .init(serviceType: "nearby", role: .browser),
    pairing: pairing,
    trustedPeerID: selectedPeer.id
)
```

The framework stores the device identity and enrolled peers in the app's device-only Keychain. Use a signed app for end-to-end testing with real Keychain storage. To forget a peer, call `try pairing.revoke(selectedPeer.id)`. Enroll again to trust a replacement device. If you want to clear the peer from both lists, revoke it on each device.

## Other connection options

The default `.automatic` role advertises and browses. Disable `automaticallyConnectsDiscoveredPeers` and `automaticallyReconnectsKnownPeers` to select a discovered peer manually with `try await nearby.connect(to: peer)`. Opt into peer-to-peer Wi-Fi with `includePeerToPeer`.

For apps that manage their own keys, the existing `NearbySession(configuration:)` API accepts a cryptographically random 32-byte `sharedKey`. Every holder of that key can authenticate. Use a distinct key for each independently trusted pair.

If `serviceType` is omitted, `NearbyConfiguration` attempts to infer the first TCP service from `NSBonjourServices`.

## Async Usage

```swift
import Nearby

struct ColorMessage: NearbyMessage {
    static let kind = "color"

    var name: String
}

let nearby = try NearbySession(
    configuration: .init(serviceType: "nearby", role: .browser),
    pairing: pairing,
    trustedPeerID: selectedPeer.id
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

    init(session: NearbySession) {
        _nearby = State(initialValue: NearbyModel(session: session))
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

Use a trusted-peer session or supply an app-managed shared key before starting a session. Connections use TLS 1.2 with the AES-128-GCM pre-shared-key cipher suite, and Nearby checks the negotiated suite before exchanging messages. This cipher suite does not provide forward secrecy. A compromised key can expose previously captured traffic, including traffic from before revocation. Bonjour discovery metadata is public. Store private data in messages sent after connection. Each frame has a four-byte big-endian length and up to 1 MiB of payload, including envelope overhead. Split larger transfers into bounded messages in the application protocol.

The package targets iOS 17, macOS 14 and watchOS 10. watchOS limits low-level networking and Bonjour on physical watches to specific use cases. Check eligibility for your watch app. [Apple TN3135](https://developer.apple.com/documentation/technotes/tn3135-low-level-networking-on-watchos)

## Public API

The main public types are:

- `NearbySession`
- `NearbyConfiguration`
- `NearbyPairing` and `NearbyTrustedPeer`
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

To verify actual Keychain persistence and rejection of stale writes on a test runner with Keychain access, run:

```sh
NEARBY_KEYCHAIN_TEST=1 swift test --filter liveKeychainRejectsStaleRevisions
```

To compile the macOS harness without signing it:

```sh
xcodebuild -scheme NearbyTestHarness -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

### Testing across an iPhone and Mac

Install the harness on both devices and allow local network access. Complete the invitation and response exchange, select the enrolled device at each end, then start the advertiser on the Mac and the browser on the phone. Connect to the Mac and send a test message in each direction. Stop both apps, relaunch, and repeat using the saved peers. Finally revoke the iPhone on the Mac while connected and try sending again. Re-enroll both devices to restore the connection.

Run the shared-LAN test first. Test `includePeerToPeer` separately away from a shared router. Record the OS versions, whether the phone was locked or the Mac asleep, and whether a connection resumed after waking or opening the apps.

## Troubleshooting

- `missingBonjourServices`: add `NSBonjourServices` to the app Info.plist.
- `missingBonjourTCPService`: add `_<service>._tcp`.
- `invalidSharedKey`: set a 32-byte random key. Both devices need the same key.
- `invalidServiceType`: keep the service type non-empty and shorter than 15 characters.
- No peers appear: use the same service type on devices with distinct installation IDs. Two instances using the same preferences share an ID and filter each other from discovery.
