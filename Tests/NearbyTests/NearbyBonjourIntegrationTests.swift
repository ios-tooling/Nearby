#if os(macOS)
import Foundation
import Testing
@testable import Nearby

struct NearbyBonjourIntegrationTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARBY_BONJOUR_TEST"] == "1",
                   "Set NEARBY_BONJOUR_TEST=1 on a Mac with Local Network access."))
    func typedMessageRoundTripsOverBonjour() async throws {
        let serviceType = "nb-\(UUID().uuidString.prefix(8).lowercased())"
        let browserID = NearbyPeer.ID(rawValue: UUID().uuidString)
        let advertiserID = NearbyPeer.ID(rawValue: UUID().uuidString)
        let key = Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
        let advertisedInfo = ["test": "Bonjour round trip"]
        let browser = NearbySession(configuration: NearbyConfiguration(
            serviceType: serviceType,
            peerDisplayName: "Nearby Test Browser",
            pingPolicy: nil,
            role: .browser,
            sharedKey: key
        ), localID: browserID.rawValue)
        let advertiser = NearbySession(configuration: NearbyConfiguration(
            serviceType: serviceType,
            peerDisplayName: "Nearby Test Advertiser",
            discoveryInfo: advertisedInfo,
            pingPolicy: nil,
            role: .advertiser,
            sharedKey: key
        ), localID: advertiserID.rawValue)
        browser.register(SmokeMessage.self)
        advertiser.register(SmokeMessage.self)

        let browserEvents = browser.events()
        let advertiserEvents = advertiser.events()
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    // SwiftPM's runner has no NSBonjourServices declaration. Start
                    // with a resolved type while keeping the real network transport.
                    try advertiser.start(serviceType: serviceType)
                    try browser.start(serviceType: serviceType)

                    var browserIterator = browserEvents.makeAsyncIterator()
                    var advertiserIterator = advertiserEvents.makeAsyncIterator()
                    let discovered = try await wait(for: "advertiser discovery", in: &browserIterator) { event in
                        if case .peerDiscovered(let peer) = event, peer.id == advertiserID { return peer }
                        return nil
                    }
                    #expect(discovered.discoveryInfo == advertisedInfo)

                    let remoteAdvertiser = try await wait(for: "browser connection", in: &browserIterator) { event in
                        if case .peerConnected(let peer) = event, peer.id == advertiserID { return peer }
                        return nil
                    }
                    let remoteBrowser = try await wait(for: "advertiser connection", in: &advertiserIterator) { event in
                        if case .peerConnected(let peer) = event, peer.id == browserID { return peer }
                        return nil
                    }

                    let request = SmokeMessage(body: "request", sequence: 1)
                    try await browser.send(request, to: remoteAdvertiser)
                    let receivedRequest = try await wait(for: "typed request", in: &advertiserIterator) { event in
                        if case .messageReceived(let message, let peer) = event, peer.id == browserID {
                            return message as? SmokeMessage
                        }
                        return nil
                    }
                    #expect(receivedRequest == request)

                    let response = SmokeMessage(body: "response", sequence: 2)
                    try await advertiser.send(response, to: remoteBrowser)
                    let receivedResponse = try await wait(for: "typed response", in: &browserIterator) { event in
                        if case .messageReceived(let message, let peer) = event, peer.id == advertiserID {
                            return message as? SmokeMessage
                        }
                        return nil
                    }
                    #expect(receivedResponse == response)
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(15))
                    await browser.stop()
                    await advertiser.stop()
                    throw SmokeTestError.deadlineExceeded
                }
                defer { group.cancelAll() }
                try await group.next()
            }
        } catch {
            await browser.stop()
            await advertiser.stop()
            throw error
        }
        await browser.stop()
        await advertiser.stop()
    }

    private func wait<Value>(for step: String, in events: inout AsyncStream<NearbyEvent>.Iterator,
                             matching: (NearbyEvent) -> Value?) async throws -> Value {
        while let event = await events.next() {
            switch event {
            case .error(let error):
                throw error
            case .stopped:
                throw SmokeTestError.interrupted(step)
            default:
                if let value = matching(event) { return value }
            }
        }
        throw SmokeTestError.interrupted(step)
    }
}

private struct SmokeMessage: NearbyMessage {
    static let kind = "test.bonjour.roundtrip"
    let body: String
    let sequence: Int
}

private enum SmokeTestError: Error, CustomStringConvertible {
    case deadlineExceeded
    case interrupted(String)

    var description: String {
        switch self {
        case .deadlineExceeded:
            "Bonjour round trip exceeded 15 seconds. Check the runner's Local Network access."
        case .interrupted(let step):
            "Nearby stopped while waiting for \(step)."
        }
    }
}
#endif
