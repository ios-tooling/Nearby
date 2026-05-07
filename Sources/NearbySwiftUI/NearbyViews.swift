import Nearby
import SwiftUI

public struct NearbySessionControls: View {
    private var model: NearbyModel

    public init(model: NearbyModel) {
        self.model = model
    }

    public var body: some View {
        HStack {
            Text(model.isActive ? "Active" : "Idle")
                .font(.headline)
                .foregroundStyle(model.isActive ? .green : .secondary)

            Spacer()

            Button {
                Task {
                    if model.isActive {
                        await model.stop()
                    } else {
                        try? await model.start()
                    }
                }
            } label: {
                Label(model.isActive ? "Stop" : "Start", systemImage: model.isActive ? "stop.fill" : "play.fill")
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

public struct NearbyPeerList: View {
    private var peers: [NearbyPeer]

    public init(peers: [NearbyPeer]) {
        self.peers = peers
    }

    public var body: some View {
        List(peers) { peer in
            NearbyPeerRow(peer: peer)
        }
    }
}

public struct NearbyPeerRow: View {
    private var peer: NearbyPeer

    public init(peer: NearbyPeer) {
        self.peer = peer
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(peer.displayName)
                    .font(.headline)

                Spacer()

                Text(peer.state.description)
                    .font(.caption)
                    .foregroundStyle(stateColor)
            }

            if !peer.discoveryInfo.isEmpty {
                Text(peer.discoveryInfo.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            if !peer.provisionedInfo.isEmpty {
                Text(peer.provisionedInfo.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }

    private var stateColor: Color {
        switch peer.state {
        case .unknown: .secondary
        case .discovered: .orange
        case .invited: .yellow
        case .connecting: .blue
        case .connected: .green
        case .provisioned: .purple
        case .disconnected: .red
        case .offline: .gray
        }
    }
}

public struct NearbyLogView: View {
    private var entries: [NearbyLogEntry]

    public init(entries: [NearbyLogEntry]) {
        self.entries = entries
    }

    public var body: some View {
        ScrollViewReader { proxy in
            List(entries) { entry in
                Text(entry.message)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(entry.level == .error ? .red : .green)
                    .id(entry.id)
            }
            .listStyle(.plain)
            .onChange(of: entries.count) {
                if let last = entries.last {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }
}

public struct NearbyDebugDashboard: View {
    private var model: NearbyModel

    public init(model: NearbyModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 12) {
            NearbySessionControls(model: model)
            NearbyPeerList(peers: model.peers)
            NearbyLogView(entries: model.log)
                .frame(minHeight: 160)
        }
    }
}
