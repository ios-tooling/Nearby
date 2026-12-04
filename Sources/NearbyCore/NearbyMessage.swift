import Foundation

public protocol NearbyMessage: Codable, Hashable, Sendable {
    static var kind: String { get }
}

public struct NearbyMessageEnvelope: Codable, Hashable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var kind: String
    public var payload: Data

    public init(version: Int = Self.currentVersion, kind: String, payload: Data) {
        self.version = version
        self.kind = kind
        self.payload = payload
    }
}

public final class NearbyMessageRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var registeredMessageKinds: [String: any NearbyMessage.Type] = [:]
    private let decoder: JSONDecoder

    public init(decoder: JSONDecoder = JSONDecoder()) {
        self.decoder = decoder
    }

    public func register<Message: NearbyMessage>(_ type: Message.Type) {
        let kind = type.kind
        lock.withLock { registeredMessageKinds[kind] = type }
    }

    public func decode(_ envelope: NearbyMessageEnvelope) throws -> any NearbyMessage {
        guard envelope.version == NearbyMessageEnvelope.currentVersion else {
            throw NearbyError.malformedMessage("Unsupported envelope version \(envelope.version).")
        }

        guard let kind = lock.withLock({ registeredMessageKinds[envelope.kind] }) else {
            throw NearbyError.unknownMessageKind(envelope.kind)
        }

        return try decode(envelope, as: kind)
    }

    public func decode<Message: NearbyMessage>(_ envelope: NearbyMessageEnvelope, as type: Message.Type) throws -> Message {
        guard envelope.kind == Message.kind else {
            throw NearbyError.malformedMessage("Expected \(Message.kind), received \(envelope.kind).")
        }

        do {
            return try decoder.decode(Message.self, from: envelope.payload)
        } catch {
            throw NearbyError.malformedMessage(error.localizedDescription)
        }
    }
}

public extension NearbyMessageRegistry {
    func decode(_ data: Data, envelopeDecoder: JSONDecoder = JSONDecoder()) throws -> any NearbyMessage {
        let envelope = try NearbyMessageEnvelope.decode(from: data, decoder: envelopeDecoder)
        return try decode(envelope)
    }
}

public extension NearbyMessageEnvelope {
    static func encode<Message: NearbyMessage>(
        _ message: Message,
        encoder: JSONEncoder = JSONEncoder()
    ) throws -> NearbyMessageEnvelope {
        do {
            return NearbyMessageEnvelope(kind: Message.kind, payload: try encoder.encode(message))
        } catch {
            throw NearbyError.malformedMessage(error.localizedDescription)
        }
    }

    static func decode(from data: Data, decoder: JSONDecoder = JSONDecoder()) throws -> NearbyMessageEnvelope {
        do {
            return try decoder.decode(NearbyMessageEnvelope.self, from: data)
        } catch {
            throw NearbyError.malformedMessage(error.localizedDescription)
        }
    }

    func encoded(encoder: JSONEncoder = JSONEncoder()) throws -> Data {
        do {
            return try encoder.encode(self)
        } catch {
            throw NearbyError.malformedMessage(error.localizedDescription)
        }
    }
}

public extension Data {
    init<Message: NearbyMessage>(nearbyMessage message: Message, encoder: JSONEncoder = JSONEncoder()) throws {
        self = try NearbyMessageEnvelope.encode(message, encoder: encoder).encoded(encoder: encoder)
    }
}
