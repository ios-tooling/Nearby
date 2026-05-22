# Nearby

Use `NearbySession` to discover nearby peers, observe connection events, and exchange typed `NearbyMessage` values.

## Overview

Nearby is split into three package targets:

- `NearbyCore` contains public models, errors, message envelopes, and event types.
- `Nearby` contains the MultipeerConnectivity transport and re-exports `NearbyCore`.
- `NearbySwiftUI` contains `NearbyModel` and reusable SwiftUI views.

The primary API is an async event stream:

```swift
let session = NearbySession(configuration: .init(serviceType: "nearby"))
try await session.start()

for await event in session.events() {
    // React to discovery, connection, message, and error events.
}
```

## Topics

### Sessions

- ``NearbySession``
- ``NearbyConfiguration``
- ``NearbyEvent``
- ``NearbyPeer``

### Messages

- ``NearbyMessage``
- ``NearbyMessageEnvelope``
- ``NearbyMessageRegistry``

### Errors

- ``NearbyError``
