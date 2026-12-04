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

The harness sources live in `NearbyTestHarness/` and its Xcode project is at the repository root. It links `NearbySwiftUI` and is the primary way to exercise the full discovery/connect/message flow against a real peer.

Tests use **Swift Testing** (`import Testing`, `@Test`), not XCTest.

## Architecture

The Swift 6 package has three library targets.

| Target          | Path                       | Purpose                                                     |
| --------------- | -------------------------- | ----------------------------------------------------------- |
| `NearbyCore`    | `Sources/NearbyCore`       | Pure-Swift models, errors, events, message envelope/registry |
| `Nearby`        | `Sources/Nearby`  | Bonjour discovery and TLS/TCP transport |
| `NearbySwiftUI` | `Sources/NearbySwiftUI`    | `@Observable` `NearbyModel` + debug dashboard views          |

`Nearby` re-exports `NearbyCore` (`@_exported import NearbyCore` in `Exports.swift`), so consumers only need `import Nearby`.

### Event flow

Use `NearbySession` to start and stop discovery, connect to a peer, and send messages. The session maintains peer and connection state under a recursive lock. It exposes events through `events()`, with an independent stream per subscriber. A generation ID keeps late callbacks from an old transport out of a restarted session.

`NearbyNetworkTransport` owns the Bonjour listener and browser appropriate to the configured role. `NearbyNetworkConnection` wraps an individual Network.framework connection. Keep the dispatch queue required by Network.framework inside the adapter. Use the injected transport for deterministic session tests.

### Device trust

`NearbyPairing` owns enrollment and revocation. The trusted session initializer selects one stored peer. Preserve the distinction between discovery metadata, the enrollment preview presented to the user, and the peer record used to authenticate connections. The Keychain backend fails closed. Inject the test backend to exercise pairing in unsigned test runners.

### Messages

After the versioned hello exchange, message traffic is wrapped in `NearbyMessageEnvelope { version, kind, payload }`. Custom message types conform to `NearbyMessage` (Codable + Hashable + Sendable + static `kind`) and **must be registered before** a peer can decode them — `session.register(MyMessage.self)`. Two built-in messages are auto-registered in the `NearbySession` initializer: `PingMessage` (`nearby.ping`) and `ProvisionMessage` (`nearby.provision`). Don't reuse those kind strings.

`ProvisionMessage` carries `[String: JSONValue]` so that provisioned peer info survives JSON encoding without resorting to `Any`. Use `JSONValue` (defined in `NearbyCore`) whenever you need a Codable, type-erased value.

### Peer lifecycle

`NearbyPeer.State` is an ordered enum: `unknown → discovered → invited → connecting → connected → provisioned → disconnected → offline`. `provisioned` means "connected and we've received their `ProvisionMessage`". Two helpers on `State` codify the only checks callers should make: `isConnected` (connected or provisioned) and `isConnectionAttemptInProgress` (invited through provisioned). Prefer these over comparing raw cases.

`NearbyPeerLifecycle` (in `Nearby`) is a small pure-logic enum extracted from `NearbySession` to keep transitions testable. New lifecycle logic with branching belongs there, not inline in network callbacks.

### SwiftUI layer

`NearbyModel` is `@MainActor @Observable`. It owns an event-consuming `Task` started in `init` and cancelled in `deinit`; it mirrors session state into observable properties and maintains a capped 500-entry `log`. Initialize it with the session configured for that host. SwiftUI views (`NearbyDebugDashboard`, etc.) live in `NearbyViews.swift`.

## Conventions specific to this repo

- All public API is `Sendable`; concurrency uses async/await and `AsyncStream`. Use the framework callback queue only where Network.framework requires one.
- `NearbySession` is `final class … @unchecked Sendable` deliberately — the lock provides the safety the compiler can't see. Don't try to "fix" this by removing `@unchecked`.
- `NearbyIdentity` persists an installation UUID separately from the visible display name. Authenticate a connection before trusting any messages. A UUID in a Bonjour record is a discovery hint.
- The README notes legacy types (`NearbyActor`, `NearbyDevice`, singleton UI wrappers) have been removed. If you see references to them in old docs or commits, they're gone — don't reintroduce.

## Info.plist requirements (test harness & any consuming app)

Declare the service (for example, `_nearby._tcp`) in `NSBonjourServices` and provide `NSLocalNetworkUsageDescription`. A sandboxed macOS harness needs the appropriate incoming and outgoing networking entitlements. A service type may be inferred from the first TCP entry. For trusted sessions, select a locally enrolled peer at both ends. The manual-key API expects the same random 32-byte key at both ends.
