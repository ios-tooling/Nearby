# Nearby

Nearby is a small async-first Swift framework for discovering and messaging nearby devices with MultipeerConnectivity. It provides a headless `Nearby` module for app logic and an optional `NearbySwiftUI` module for debug dashboards and simple app UI.

## Installation

Add this package to an app target and link:

- `Nearby` for the core async connectivity API.
- `NearbySwiftUI` when you want the bundled SwiftUI model and views.

## Info.plist

MultipeerConnectivity requires Bonjour service declarations. The service type must be shorter than 15 characters.

```xml
<key>NSBonjourServices</key>
<array>
    <string>_nearby._tcp</string>
    <string>_nearby._udp</string>
</array>
```

Create the session with the matching service type:

```swift
let nearby = NearbySession(
    configuration: NearbyConfiguration(serviceType: "nearby")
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
    configuration: NearbyConfiguration(serviceType: "nearby")
)

nearby.register(ColorMessage.self)
try await nearby.start()

for await event in nearby.events() {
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
    @State private var nearby = NearbyModel(
        session: NearbySession(configuration: .init(serviceType: "nearby"))
    )

    var body: some View {
        NearbyDebugDashboard(model: nearby)
            .task {
                try? await nearby.start()
            }
    }
}
```

`NearbyModel` observes the public `NearbySession.events()` stream and keeps `isActive`, `peers`, and `log` updated for SwiftUI.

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

Build the macOS harness without local code signing requirements:

```sh
xcodebuild -scheme NearbyTestHarness -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

## Troubleshooting

- `missingBonjourServices`: add `NSBonjourServices` to the app Info.plist.
- `missingBonjourTCPService`: add `_<service>._tcp`.
- `missingBonjourUDPService`: add `_<service>._udp`.
- `invalidServiceType`: keep the service type non-empty and shorter than 15 characters.
- No peers appear: run on separate devices or app instances that share the same service type.
