import Testing
@testable import Nearby

struct NearbyEventBrokerTests {
    @Test func emitsEventsToEveryActiveStream() async {
        let broker = NearbyEventBroker()
        let peer = NearbyPeer(id: .init(rawValue: "peer"), displayName: "Peer", state: .discovered)
        var firstIterator = broker.stream().makeAsyncIterator()
        var secondIterator = broker.stream().makeAsyncIterator()

        broker.emit(.peerDiscovered(peer))

        let firstEvent = await firstIterator.next()
        let secondEvent = await secondIterator.next()
        expectPeerDiscovered(firstEvent, peer: peer)
        expectPeerDiscovered(secondEvent, peer: peer)
    }

    @Test func finishClosesActiveStreams() async {
        let broker = NearbyEventBroker()
        var iterator = broker.stream().makeAsyncIterator()

        broker.finish()

        let event = await iterator.next()
        #expect(event == nil)
    }

    private func expectPeerDiscovered(_ event: NearbyEvent?, peer expectedPeer: NearbyPeer) {
        guard case .peerDiscovered(let peer) = event else {
            Issue.record("Expected peerDiscovered event.")
            return
        }

        #expect(peer == expectedPeer)
    }
}
