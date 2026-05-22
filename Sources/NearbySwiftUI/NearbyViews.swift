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
                NearbyKeyValueList(entries: peer.discoveryInfo.map { ($0.key, $0.value) })
            }

            if !peer.provisionedInfo.isEmpty {
                NearbyKeyValueList(entries: peer.provisionedInfo.map { ($0.key, String(describing: $0.value)) })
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
                    .foregroundStyle(color(for: entry.level))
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

    private func color(for level: NearbyLogEntry.Level) -> Color {
        switch level {
        case .error: .red
        case .warning: .orange
        case .info: .primary
        case .debug: .secondary
        }
    }
}

struct NearbyKeyValueList: View {
    let entries: [(key: String, value: String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(entries.sorted(by: { $0.key < $1.key }), id: \.key) { entry in
                HStack(spacing: 4) {
                    Text(entry.key)
                        .font(.caption.bold())
                    Text(entry.value)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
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
                .layoutPriority(1)
        }
    }
}
