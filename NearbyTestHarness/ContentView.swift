//
//  ContentView.swift
//  NearbyTestHarness
//
//  Created by Ben Gottlieb on 3/24/25.
//

import NearbySwiftUI
import SwiftUI

struct ContentView: View {
    @State private var nearby = NearbyModel(session: NearbySession())
    @State private var counter = 0
	
    var body: some View {
        @Bindable var nearby = nearby

        VStack(spacing: 12) {
            HStack {
                Button {
                    Task {
                        try? await nearby.broadcast(TestTextMessage(text: "Hello nearby peer", sentAt: .now))
                    }
                } label: {
                    Label("Send Text", systemImage: "text.bubble")
                }
                .disabled(!hasConnectedPeers)

                Button {
                    counter += 1
                    let value = counter
                    Task {
                        try? await nearby.broadcast(TestCounterMessage(value: value, sentAt: .now))
                    }
                } label: {
                    Label("Send Counter", systemImage: "number.circle")
                }
                .disabled(!hasConnectedPeers)

                Spacer()
            }

            HStack {
                Toggle("Auto-connect new peers", isOn: $nearby.automaticallyConnectsDiscoveredPeers)
                Toggle("Auto-reconnect known peers", isOn: $nearby.automaticallyReconnectsKnownPeers)
            }
            .toggleStyle(.switch)

            NearbyDebugDashboard(model: nearby)
        }
        .padding()
        .toolbar {
            Button {
                Task {
                    await nearby.updateProvisionedInfo([
                        "paired": .bool(true),
                        "updatedAt": .string(Date.now.formatted())
                    ])
                }
            } label: {
                Label("Provision", systemImage: "person.crop.circle.badge.checkmark")
            }
        }
        .task {
            nearby.register(TestTextMessage.self)
            nearby.register(TestCounterMessage.self)
            try? await nearby.updateDiscoveryInfo(["test": "name"])
            await nearby.updateProvisionedInfo(["paired": .bool(true)])
            try? await nearby.start()
        }
    }

    private var hasConnectedPeers: Bool {
        nearby.peers.contains { $0.state.isConnected }
    }
}

#Preview {
    ContentView()
}
