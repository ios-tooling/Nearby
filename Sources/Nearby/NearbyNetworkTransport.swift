import Foundation
import Network
import NearbyCore

/// Publishes a versioned Nearby record. Chunking preserves arbitrary UTF-8 discovery keys
/// and values without relying on DNS-SD TXT's case-insensitive key semantics.
struct NearbyAdvertisement: Codable, Equatable {
    let id: String
    let displayName: String
    let info: [String: String]
    let role: String

    var advertisingRole: NearbyConfiguration.Role? {
        switch role {
        case "automatic": .automatic
        case "advertiser": .advertiser
        default: nil
        }
    }

    private static let maximumSize = 1300
    private static let chunkSize = 240
    private static let version = "1"

    func record() throws -> NWTXTRecord {
        guard !displayName.isEmpty, UUID(uuidString: id)?.uuidString == id, advertisingRole != nil else {
            throw NearbyError.failedToStartAdvertising("Invalid local identity or role.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(self)
        guard bytes.count <= Self.maximumSize else { throw Self.oversize }
        var record = NWTXTRecord(["v": Self.version])
        for (index, offset) in stride(from: 0, to: bytes.count, by: Self.chunkSize).enumerated() {
            let part = bytes.subdata(in: offset..<min(offset + Self.chunkSize, bytes.count))
            guard record.setEntry(.data(part), for: "p\(index)") else { throw Self.oversize }
        }
        guard record.data.count <= Self.maximumSize else { throw Self.oversize }
        return record
    }

    static func read(_ record: NWTXTRecord) -> Self? {
        guard record.data.count <= maximumSize, record["v"] == version else { return nil }
        var bytes = Data()
        var index = 0
        while let part = record.getEntry(for: "p\(index)")?.data {
            guard !part.isEmpty, part.count <= chunkSize else { return nil }
            bytes.append(part)
            index += 1
        }
        guard record.count == index + 1,
              let value = try? JSONDecoder().decode(Self.self, from: bytes),
              !value.displayName.isEmpty, UUID(uuidString: value.id)?.uuidString == value.id,
              value.advertisingRole != nil else { return nil }
        return value
    }

    private static var oversize: NearbyError {
        .failedToStartAdvertising("Nearby discovery metadata exceeds the \(maximumSize)-byte Bonjour TXT limit.")
    }
}

final class NearbyNetworkTransport: NearbyTransport, @unchecked Sendable {
    private let configuration: NearbyConfiguration
    private let type: String
    private let localID: String
    private let onEvent: @Sendable (NearbyNetworkEvent) -> Void
    private let queue = DispatchQueue(label: "Nearby.Network")
    private let listener: NWListener?
    private let browser: NWBrowser?
    private let lock = NSLock()
    private var results: [String: Result] = [:]

    private struct Result: Equatable {
        let advertisement: NearbyAdvertisement
        let endpoint: NWEndpoint
    }

    init(configuration: NearbyConfiguration, serviceType: String, localID: String,
         onEvent: @escaping @Sendable (NearbyNetworkEvent) -> Void) throws {
        self.configuration = configuration
        type = "_\(serviceType)._tcp"
        self.localID = localID
        self.onEvent = onEvent
        if configuration.role == .browser {
            listener = nil
        } else {
            let parameters = try NearbyTLS.parameters(for: configuration)
            do { listener = try NWListener(using: parameters) }
            catch { throw NearbyError.failedToStartAdvertising(error.localizedDescription) }
        }
        if configuration.role == .advertiser {
            browser = nil
        } else {
            browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: nil),
                                using: try NearbyTLS.parameters(for: configuration))
        }
    }

    deinit { stop() }

    func start(discoveryInfo: [String: String]) throws {
        try updateDiscoveryInfo(discoveryInfo)
        if let listener {
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { connection.cancel(); return }
                onEvent(.incoming(NearbyNetworkConnection(connection, queue: queue)))
            }
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .waiting(let error):
                    self?.onEvent(.error(.failedToStartAdvertising(error.localizedDescription)))
                case .failed(let error):
                    self?.onEvent(.failed(.failedToStartAdvertising(error.localizedDescription)))
                default: break
                }
            }
            listener.start(queue: queue)
        }
        if let browser {
            browser.browseResultsChangedHandler = { [weak self] snapshot, _ in
                self?.updateResults(snapshot)
            }
            browser.stateUpdateHandler = { [weak self] state in
                switch state {
                case .waiting(let error):
                    self?.onEvent(.error(.failedToStartBrowsing(error.localizedDescription)))
                case .failed(let error):
                    self?.onEvent(.failed(.failedToStartBrowsing(error.localizedDescription)))
                default: break
                }
            }
            browser.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        browser?.cancel()
    }

    func updateDiscoveryInfo(_ info: [String: String]) throws {
        guard let listener else { return }
        let advertisement = NearbyAdvertisement(id: localID, displayName: configuration.peerDisplayName,
                                               info: info, role: configuration.role == .automatic ? "automatic" : "advertiser")
        listener.service = NWListener.Service(name: localID, type: type, txtRecord: try advertisement.record())
    }

    func connect(to peerID: String) throws -> any NearbyConnection {
        guard let endpoint = lock.withLock({ results[peerID]?.endpoint }) else {
            throw NearbyError.peerNotConnected(.init(rawValue: peerID))
        }
        let connection = NWConnection(to: endpoint, using: try NearbyTLS.parameters(for: configuration))
        return NearbyNetworkConnection(connection, queue: queue)
    }

    private func updateResults(_ snapshot: Set<NWBrowser.Result>) {
        var current: [String: Result] = [:]
        for item in snapshot {
            guard case .bonjour(let record) = item.metadata,
                  let advertisement = NearbyAdvertisement.read(record), advertisement.id != localID else { continue }
            current[advertisement.id] = Result(advertisement: advertisement, endpoint: item.endpoint)
        }

        let previous = lock.withLock {
            let previous = results
            results = current
            return previous
        }
        for id in previous.keys where current[id] == nil { onEvent(.lost(id: id)) }
        for (id, result) in current where previous[id] != result {
            let ad = result.advertisement
            if let role = ad.advertisingRole {
                onEvent(.found(id: id, displayName: ad.displayName, discoveryInfo: ad.info, role: role))
            }
        }
    }
}
