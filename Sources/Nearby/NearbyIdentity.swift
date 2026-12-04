import Foundation

enum NearbyIdentity {
    private static let lock = NSLock()
    private static let defaultsKey = "nearby.network.installationID"

    /// Independent of the user-visible name, so renaming a device preserves its peer identity.
    static func localID(defaults: UserDefaults = .standard) -> String {
        lock.withLock {
            if let value = defaults.string(forKey: defaultsKey), let id = UUID(uuidString: value) {
                return id.uuidString
            }
            let id = UUID().uuidString
            defaults.set(id, forKey: defaultsKey)
            return id
        }
    }
}
