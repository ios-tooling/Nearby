import Foundation

enum NearbyConnectionRole {
    static func shouldInvite(localDisplayName: String, remoteDisplayName: String) -> Bool {
        switch localDisplayName.localizedStandardCompare(remoteDisplayName) {
        case .orderedAscending:
            true
        case .orderedSame:
            localDisplayName < remoteDisplayName
        case .orderedDescending:
            false
        }
    }
}
