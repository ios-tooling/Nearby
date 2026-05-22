# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build & Test

```sh
swift test                                    # run the full test suite
swift test --filter NearbySessionTests        # run a single test type
swift test --filter updatingDiscoveryInfo     # filter by test method name substring
swift build                                   # build the package
```

Build the macOS harness app (no code signing needed for local checks):

```sh
xcodebuild -scheme NearbyTestHarness -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

The harness lives in `NearbyTestHarness/` with its own `.xcodeproj`. It links `NearbySwiftUI` and is the primary way to exercise the full discovery/connect/message flow against a real peer.

Tests use **Swift Testing** (`import Testing`, `@Test`), not XCTest.

## Architecture

Swift 6 package, three targets. Note the path mismatch:

| Target          | Path                       | Purpose                                                     |
| --------------- | -------------------------- | ----------------------------------------------------------- |
| `NearbyCore`    | `Sources/NearbyCore`       | Pure-Swift models, errors, events, message envelope/registry |
| `Nearby`        | `Sources/NearbyMultipeer`  | MultipeerConnectivity transport — the library's main product |
| `NearbySwiftUI` | `Sources/NearbySwiftUI`    | `@Observable` `NearbyModel` + debug dashboard views          |

The `Nearby` library compiles from `Sources/NearbyMultipeer/` (declared via `path:` in `Package.swift`) — there's no `Sources/Nearby/` directory.

`Nearby` re-exports `NearbyCore` (`@_exported import NearbyCore` in `Exports.swift`), so consumers only need `import Nearby`.

### Event flow

`NearbySession` is the single entry point. It owns:

- `MCNearbyServiceBrowser` + `MCNearbyServiceAdvertiser` (one of each, both always running when active)
- Per-peer `MCSession` instances keyed by `NearbyPeer.ID`
- Per-peer ping/timeout `Task`s driven by `NearbyConfiguration.PingPolicy`
- A `NearbyMessageRegistry` for decoding inbound envelopes

External state is exposed as `AsyncStream<NearbyEvent>` via `session.events`. Internally, `NearbyEventBroker` fans a single emit out to every active stream consumer — multiple subscribers are supported and required for `NearbyModel` to coexist with app code.

Session mutation is guarded by an `NSRecursiveLock` (not an actor) because `MCSessionDelegate` callbacks are nonisolated and need re-entrant access. When adding state, follow the same `lock.withLock { ... }` pattern already in `NearbySession.swift`; do not introduce GCD or queues (`/Users/ben/CLAUDE.md` rule).

### Messages

All wire traffic is wrapped in `NearbyMessageEnvelope { version, kind, payload }`. Custom message types conform to `NearbyMessage` (Codable + Hashable + Sendable + static `kind`) and **must be registered before** a peer can decode them — `session.register(MyMessage.self)`. Two built-in messages are auto-registered in the `NearbySession` initializer: `PingMessage` (`nearby.ping`) and `ProvisionMessage` (`nearby.provision`). Don't reuse those kind strings.

`ProvisionMessage` carries `[String: JSONValue]` so that provisioned peer info survives JSON encoding without resorting to `Any`. Use `JSONValue` (defined in `NearbyCore`) whenever you need a Codable, type-erased value.

### Peer lifecycle

`NearbyPeer.State` is an ordered enum: `unknown → discovered → invited → connecting → connected → provisioned → disconnected → offline`. `provisioned` means "connected and we've received their `ProvisionMessage`". Two helpers on `State` codify the only checks callers should make: `isConnected` (connected or provisioned) and `isConnectionAttemptInProgress` (invited through provisioned). Prefer these over comparing raw cases.

`NearbyPeerLifecycle` (in `NearbyMultipeer`) is a small pure-logic enum extracted from `NearbySession` to keep transitions testable. New lifecycle logic with branching belongs there, not inline in the delegate callbacks.

### SwiftUI layer

`NearbyModel` is `@MainActor @Observable`. It owns an event-consuming `Task` started in `init` and cancelled in `deinit`; it mirrors session state into observable properties and maintains a capped 500-entry `log`. It defaults to `NearbySession.shared` but accepts any session for testing. SwiftUI views (`NearbyDebugDashboard`, etc.) live in `NearbyViews.swift`.

## Conventions specific to this repo

- All public API is `Sendable`; concurrency uses async/await and `AsyncStream`. No Combine, no GCD.
- `NearbySession` is `final class … @unchecked Sendable` deliberately — the lock provides the safety the compiler can't see. Don't try to "fix" this by removing `@unchecked`.
- `MCPeerID.nearbyLocalPeerID(displayName:)` persists the local `MCPeerID` to disk so the peer ID stays stable across launches. Do not create raw `MCPeerID(displayName:)` for the local peer.
- The README notes legacy types (`NearbyActor`, `NearbyDevice`, singleton UI wrappers) have been removed. If you see references to them in old docs or commits, they're gone — don't reintroduce.

## Info.plist requirements (test harness & any consuming app)

MultipeerConnectivity refuses to run without Bonjour declarations. The harness's `Info.plist` declares `_nearby._tcp` / `_nearby._udp`, and `NearbyConfiguration(serviceType:)` must match (or be omitted, in which case it's inferred from the first `_tcp` entry). Service type must be 1–14 characters; `NearbyConfiguration.validate` enforces this and will throw `invalidServiceType`.
