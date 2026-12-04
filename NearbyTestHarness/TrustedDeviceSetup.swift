import NearbySwiftUI
import SwiftUI

struct TrustedDeviceSetup: View {
    private struct PairingItem {
        var text: String
        var peer: NearbyTrustedPeer
    }

    let start: (NearbySession, NearbyConfiguration.Role, NearbyTrustedPeer?) async throws -> Void

    @State private var pairing = NearbyPairing()
    @State private var displayName = ProcessInfo.processInfo.hostName
    @State private var includePeerToPeer = false
    @State private var peers: [NearbyTrustedPeer] = []
    @State private var peerToRevoke: NearbyTrustedPeer?
    @State private var review: PairingItem?
    @State private var status: String?
    @State private var isStarting = false

    #if os(macOS)
    @State private var invitation: String?
    private let role: NearbyConfiguration.Role = .advertiser
    #else
    @State private var response: PairingItem?
    private let role: NearbyConfiguration.Role = .browser
    #endif

    var body: some View {
        Form {
            Section("This Device") {
                TextField("Device name", text: $displayName)
                Toggle("Include peer-to-peer Wi-Fi", isOn: $includePeerToPeer)
            }

            enrollment
            trustedDevices

            if let status {
                Text(status)
            }
        }
        .formStyle(.grouped)
        .disabled(isStarting)
        .task { refreshTrustedDevices() }
        .confirmationDialog(
            "Remove trusted device?",
            isPresented: Binding(
                get: { peerToRevoke != nil },
                set: { if !$0 { peerToRevoke = nil } }
            ),
            titleVisibility: .visible,
            presenting: peerToRevoke
        ) { peer in
            Button("Remove Device", role: .destructive) { revoke(peer) }
        } message: { peer in
            Text("Remove \(peer.displayName) (\(peer.harnessID)). You’ll need to pair again before connecting.")
        }
    }

    private var localName: String {
        displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @ViewBuilder
    private var enrollment: some View {
        #if os(macOS)
        Section("Invite an iPhone") {
            if let invitation {
                Button("Copy Invitation") { copy(invitation, label: "Invitation") }
                Button("Cancel Invitation", role: .destructive) { cancel(invitation) }
                Button("Replace Invitation", action: createInvitation)
                    .disabled(localName.isEmpty)
                if let sender = try? NearbyPairing.inspectInvitation(invitation) {
                    Text("This Mac’s device ID: \(sender.harnessID)")
                        .font(.caption.monospaced())
                }
                Text("Paste the invitation on the iPhone within five minutes. Then copy the iPhone’s response and paste it here.")
                    .foregroundStyle(.secondary)
                if let review {
                    Text("Confirm \(review.peer.displayName) (\(review.peer.harnessID)) is the iPhone you’re pairing with.")
                    Button("Confirm Device") { confirm(review) }
                    Button("Discard Response") { self.review = nil }
                } else {
                    PasteButton(payloadType: String.self) { values in
                        if let text = values.first { previewResponse(text) }
                    }
                    .accessibilityLabel("Paste pairing response")
                }
            } else {
                Button("Create Invitation", action: createInvitation)
                    .disabled(localName.isEmpty)
                Text("Share the invitation privately with the iPhone you want to trust.")
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.borderless)
        .task(id: invitation) {
            guard let invitation else { return }
            try? await Task.sleep(for: .seconds(300))
            guard !Task.isCancelled, self.invitation == invitation else { return }
            self.invitation = nil
            review = nil
            status = "The invitation expired. Create another to continue pairing."
        }
        #else
        Section("Pair with a Mac") {
            if let response {
                Button("Copy Response") { copy(response.text, label: "Response") }
                Button("Pair Another Device") {
                    self.response = nil
                    status = nil
                }
                if let sender = try? NearbyPairing.inspectResponse(response.text) {
                    Text("This iPhone’s device ID: \(sender.harnessID)")
                        .font(.caption.monospaced())
                }
                Text("Paste the response on the Mac and confirm this iPhone before starting a session.")
                    .foregroundStyle(.secondary)
            } else if let review {
                Text("Accept the invitation if you recognize \(review.peer.displayName) (\(review.peer.harnessID)) as the Mac that sent it.")
                Button("Accept Invitation") { accept(review) }
                    .disabled(localName.isEmpty)
                Button("Decline Invitation", role: .destructive) { cancel(review.text) }
            } else {
                Text("Create an invitation on the Mac and paste it here to review.")
                    .foregroundStyle(.secondary)
                PasteButton(payloadType: String.self) { values in
                    if let text = values.first { previewInvitation(text) }
                }
                .accessibilityLabel("Paste pairing invitation")
            }
        }
        .buttonStyle(.borderless)
        .task(id: response?.text) {
            guard let response else { return }
            try? await Task.sleep(for: .seconds(300))
            guard !Task.isCancelled, self.response?.text == response.text else { return }
            self.response = nil
        }
        #endif
    }

    private var trustedDevices: some View {
        Section("Trusted Devices") {
            if peers.isEmpty {
                Text("Paired devices appear here.")
                    .foregroundStyle(.secondary)
            }
            ForEach(peers, id: \.id) { peer in
                VStack(alignment: .leading) {
                    Text(peer.displayName)
                    Text("Device ID: \(peer.harnessID)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Start Session") {
                            Task { await startSession(with: peer) }
                        }
                        .accessibilityLabel("Start session with \(peer.displayName), device ID \(peer.harnessID)")

                        Button("Remove", role: .destructive) { peerToRevoke = peer }
                            .accessibilityLabel("Remove \(peer.displayName), device ID \(peer.harnessID)")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    #if os(macOS)
    private func createInvitation() {
        do {
            invitation = try pairing.createInvitation(displayName: localName)
            review = nil
            status = nil
        } catch {
            status = error.localizedDescription
        }
    }

    private func previewResponse(_ text: String) {
        do {
            let payload = text.trimmingCharacters(in: .whitespacesAndNewlines)
            review = PairingItem(text: payload, peer: try NearbyPairing.inspectResponse(payload))
            status = nil
        } catch {
            status = error.localizedDescription
        }
    }

    private func confirm(_ review: PairingItem) {
        defer { self.review = nil }
        do {
            let peer = try pairing.confirmResponse(review.text)
            invitation = nil
            status = "Paired with \(peer.displayName)."
            refreshTrustedDevices()
        } catch {
            status = error.localizedDescription
        }
    }
    #else
    private func previewInvitation(_ text: String) {
        do {
            let payload = text.trimmingCharacters(in: .whitespacesAndNewlines)
            review = PairingItem(text: payload, peer: try NearbyPairing.inspectInvitation(payload))
            status = nil
        } catch {
            status = error.localizedDescription
        }
    }

    private func accept(_ review: PairingItem) {
        defer { self.review = nil }
        do {
            let text = try pairing.acceptInvitation(review.text, displayName: localName)
            response = PairingItem(text: text, peer: review.peer)
            status = "Invitation accepted. Copy the response to finish pairing on the Mac."
            refreshTrustedDevices()
        } catch {
            status = error.localizedDescription
        }
    }
    #endif

    private func cancel(_ invitation: String) {
        defer { review = nil }
        do {
            try pairing.rejectInvitation(invitation)
            #if os(macOS)
            self.invitation = nil
            status = "Invitation canceled."
            #else
            status = "Invitation declined."
            #endif
        } catch {
            status = error.localizedDescription
        }
    }

    private func refreshTrustedDevices() {
        do {
            peers = try pairing.trustedPeers()
        } catch {
            peers = []
            status = error.localizedDescription
        }
    }

    private func revoke(_ peer: NearbyTrustedPeer) {
        do {
            try pairing.revoke(peer.id)
            #if os(macOS)
            invitation = nil
            review = nil
            #else
            if response?.peer.id == peer.id { response = nil }
            #endif
            status = "Removed \(peer.displayName) from Trusted Devices."
            refreshTrustedDevices()
        } catch {
            status = error.localizedDescription
        }
    }

    private func copy(_ text: String, label: String) {
        status = HarnessClipboard.copy(text) ? "\(label) copied." : "Could not copy \(label.lowercased())."
    }

    private func startSession(with peer: NearbyTrustedPeer) async {
        guard !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        do {
            let configuration = NearbyConfiguration(
                peerDisplayName: localName,
                role: role,
                includePeerToPeer: includePeerToPeer
            )
            let session = try NearbySession(configuration: configuration, pairing: pairing, trustedPeerID: peer.id)
            try await start(session, role, peer)
        } catch {
            status = error.localizedDescription
        }
    }
}

extension NearbyTrustedPeer {
    var harnessID: String { String(id.uuidString.suffix(8)) }
}
