# Nearby

Use `NearbySession` to discover nearby peers, observe connection events, and exchange typed `NearbyMessage` values.

## Overview

Nearby is split into three package targets:

- `NearbyCore` contains public models, errors, message envelopes, and event types.
- `Nearby` contains the Bonjour and Network.framework transport and re-exports `NearbyCore`.
- `NearbySwiftUI` contains `NearbyModel` and reusable SwiftUI views.

The primary API is an async event stream:

```swift
let session = try NearbySession(
    configuration: .init(serviceType: "nearby", role: .browser),
    pairing: pairing,
    trustedPeerID: selectedPeer.id
)
let events = session.events()
try await session.start()

for await event in events {
    // React to discovery, connection, message, and error events.
}
```

## Topics

### Sessions

- ``NearbySession``
- ``NearbyConfiguration``
- ``NearbyEvent``
- ``NearbyPeer``

### Device pairing

- ``NearbyPairing``
- ``NearbyTrustedPeer``

### Messages

- ``NearbyMessage``
- ``NearbyMessageEnvelope``
- ``NearbyMessageRegistry``

### Errors

- ``NearbyError``
