import Foundation

public struct NearbyLogEntry: Identifiable, Hashable, Sendable {
    public enum Level: String, Codable, Sendable {
        case debug
        case info
        case warning
        case error
    }

    public var id: UUID
    public var date: Date
    public var level: Level
    public var message: String

    public init(id: UUID = UUID(), date: Date = .now, level: Level = .info, message: String) {
        self.id = id
        self.date = date
        self.level = level
        self.message = message
    }
}
