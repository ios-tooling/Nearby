import NearbyCore

enum NearbyConnectionRole {
    /// Two dual-role peers use the same bytewise UUID ordering regardless of locale or display name.
    static func shouldInitiate(
        localID: String, role: NearbyConfiguration.Role,
        remoteID: String, remoteRole: NearbyConfiguration.Role
    ) -> Bool {
        guard localID != remoteID, role != .advertiser, remoteRole != .browser else { return false }
        return role == .browser || remoteRole == .advertiser || localID < remoteID
    }
}
