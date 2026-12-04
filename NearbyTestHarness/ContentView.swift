//
//  ContentView.swift
//  NearbyTestHarness
//
//  Created by Ben Gottlieb on 3/24/25.
//

import CryptoKit
import NearbySwiftUI
import SwiftUI

struct ContentView: View {
    private enum Mode: String {
        case trustedDevices
        case sharedKey
    }

    @State private var mode: Mode = .trustedDevices
    @State private var nearby: NearbyModel?
    @State private var sessionRole: NearbyConfiguration.Role = .automatic
    @State private var trustedPeer: NearbyTrustedPeer?
    @State private var isStarting = false

    var body: some View {
        Group {
            if let nearby {
                SessionView(nearby: nearby, role: sessionRole, trustedPeer: trustedPeer) {
                    self.nearby = nil
                    trustedPeer = nil
                }
            } else {
                VStack {
                    Picker("Connection mode", selection: $mode) {
                        Text("Trusted Devices").tag(Mode.trustedDevices)
                        Text("Shared Key").tag(Mode.sharedKey)
                    }
                    .pickerStyle(.segmented)
                    .disabled(isStarting)

                    switch mode {
                    case .trustedDevices:
                        TrustedDeviceSetup(start: start)
                    case .sharedKey:
                        SharedKeySetup { session, role in
                            try await start(session, role: role, trustedPeer: nil)
                        }
                    }
                }
            }
        }
        .padding()
    }

    private func start(_ session: NearbySession, role: NearbyConfiguration.Role, trustedPeer: NearbyTrustedPeer?) async throws {
        isStarting = true
        defer { isStarting = false }
        let nearby = NearbyModel(session: session)
        nearby.register(TestTextMessage.self)
        nearby.register(TestCounterMessage.self)
        await nearby.updateProvisionedInfo(["harness": .bool(true)])
        try await nearby.start()
        sessionRole = role
        self.trustedPeer = trustedPeer
        self.nearby = nearby
    }
}

private struct SharedKeySetup: View {
    let start: (NearbySession, NearbyConfiguration.Role) async throws -> Void

    @State private var role: NearbyConfiguration.Role = .automatic
    @State private var includePeerToPeer = false
    @State private var encodedKey = ""
    @State private var isStarting = false
    @State private var status: String?

    var body: some View {
        Form {
            Section("Discovery") {
                Picker("Role", selection: $role) {
                    Text("Automatic").tag(NearbyConfiguration.Role.automatic)
                    Text("Browser").tag(NearbyConfiguration.Role.browser)
                    Text("Advertiser").tag(NearbyConfiguration.Role.advertiser)
                }
                Toggle("Include peer-to-peer Wi-Fi", isOn: $includePeerToPeer)
                Text("For a manual connection, start one device as Advertiser. Start the other as Browser and choose Connect next to the advertiser. For automatic connections, choose Automatic on both.")
                    .foregroundStyle(.secondary)
            }

            Section("Shared Key") {
                SecureField("Base64 shared key", text: $encodedKey)
                    #if !os(macOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .onChange(of: encodedKey) { status = nil }

                Button("Generate Key", action: generateKey)
                    .buttonStyle(.borderless)
                Button("Copy Key", action: copyKey)
                    .buttonStyle(.borderless)
                    .disabled(sharedKey == nil)

                PasteButton(payloadType: String.self) { values in
                    if let text = values.first { encodedKey = text }
                }

                Text("Generate a key on one device, then copy it through a trusted channel and paste it into the secure field on the other device. The key must contain 32 random bytes encoded as Base64.")
                    .foregroundStyle(.secondary)
            }

            Button("Start Session") {
                Task { await startSession() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(sharedKey == nil)

            if let status {
                Text(status)
            }
        }
        .disabled(isStarting)
        .formStyle(.grouped)
    }

    private var sharedKey: Data? {
        let text = encodedKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let key = Data(base64Encoded: text), key.count == 32 else { return nil }
        return key
    }

    private func generateKey() {
        let key = SymmetricKey(size: .bits256)
        encodedKey = key.withUnsafeBytes { Data($0) }.base64EncodedString()
    }

    private func copyKey() {
        guard let sharedKey else { return }
        status = HarnessClipboard.copy(sharedKey.base64EncodedString()) ? "Key copied." : "Could not copy the key."
    }

    private func startSession() async {
        guard !isStarting, let sharedKey else { return }
        isStarting = true
        status = nil
        defer { isStarting = false }
        let session = NearbySession(configuration: NearbyConfiguration(
            discoveryInfo: ["test": "name"],
            automaticallyConnectsDiscoveredPeers: role != .browser,
            role: role,
            includePeerToPeer: includePeerToPeer,
            sharedKey: sharedKey
        ))
        do {
            try await start(session, role)
            encodedKey = ""
        } catch {
            status = error.localizedDescription
        }
    }
}

private struct SessionView: View {
    @Bindable var nearby: NearbyModel
    let role: NearbyConfiguration.Role
    let trustedPeer: NearbyTrustedPeer?
    let onStop: () -> Void

    @State private var counter = 0
    @State private var isStopping = false
    @State private var actionError: String?
    @State private var showsRemovalConfirmation = false
    @State private var removedTrustedPeer = false

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(nearby.isActive ? role.rawValue.capitalized : "Session inactive")
                    .font(.headline)
                Spacer()
                Button(nearby.isActive ? "Stop Session" : "Back to Setup") {
                    Task {
                        isStopping = true
                        await nearby.stop()
                        onStop()
                    }
                }
                .disabled(isStopping)
            }

            if let trustedPeer {
                HStack {
                    VStack(alignment: .leading) {
                        Text(trustedPeer.displayName)
                        Text("Device ID: \(trustedPeer.harnessID)")
                            .font(.caption.monospaced())
                    }
                    Spacer()
                    Button("Remove Trust", role: .destructive) { showsRemovalConfirmation = true }
                        .disabled(isStopping || removedTrustedPeer)
                }
            }

            HStack {
                Button("Send Text") {
                    send(TestTextMessage(text: "Hello nearby peer", sentAt: .now))
                }

                Button("Send Counter") {
                    counter += 1
                    send(TestCounterMessage(value: counter, sentAt: .now))
                }

                Button("Provision") {
                    Task {
                        await nearby.updateProvisionedInfo([
                            "harness": .bool(true),
                            "updatedAt": .string(Date.now.formatted())
                        ])
                    }
                }
            }
            .disabled(isStopping || !nearby.peers.contains { $0.state.isConnected })

            if let actionError {
                Text(actionError)
                    .foregroundStyle(.red)
            }

            VStack {
                Toggle("Auto-connect new peers", isOn: $nearby.automaticallyConnectsDiscoveredPeers)
                Toggle("Auto-reconnect known peers", isOn: $nearby.automaticallyReconnectsKnownPeers)
            }
            .toggleStyle(.switch)

            List(nearby.peers) { peer in
                HStack {
                    NearbyPeerRow(peer: peer)

                    if role != .advertiser && (peer.state == .discovered || peer.state == .disconnected) {
                        Button("Connect") { connect(to: peer) }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Connect to \(peer.displayName)")
                            .disabled(isStopping)
                    }
                }
            }
            NearbyLogView(entries: nearby.log)
                .layoutPriority(1)
        }
        .confirmationDialog(
            "Remove trusted device?",
            isPresented: $showsRemovalConfirmation,
            titleVisibility: .visible,
            presenting: trustedPeer
        ) { peer in
            Button("Remove Device", role: .destructive) { revoke(peer) }
        } message: { peer in
            Text("Remove \(peer.displayName) (\(peer.harnessID)). This ends the session and you’ll need to pair again.")
        }
    }

    private func revoke(_ peer: NearbyTrustedPeer) {
        do {
            try NearbyPairing().revoke(peer.id)
            removedTrustedPeer = true
            actionError = nil
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func connect(to peer: NearbyPeer) {
        Task {
            actionError = nil
            do {
                try await nearby.connect(to: peer)
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    private func send(_ message: some NearbyMessage) {
        Task {
            actionError = nil
            do {
                try await nearby.broadcast(message)
            } catch {
                actionError = error.localizedDescription
            }
        }
    }
}

#Preview {
    ContentView()
}
