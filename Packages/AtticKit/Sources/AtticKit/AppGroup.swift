import Foundation

/// Names shared by the app and its extensions. They must match the entitlements in
/// `project.yml`.
public enum AppGroup {
    /// From each target's Info.plist (`AtticAppGroup`), which the build fills in from
    /// `ATTIC_APP_GROUP`: the group's name differs between iOS and the Mac.
    public static let identifier = Bundle.main.object(forInfoDictionaryKey: "AtticAppGroup") as? String
        ?? "group.com.anthony.Attic"
    /// The Keychain access group: the team prefix is added by the entitlements, so the
    /// lookup leaves it out and the system fills in the first group the process has.
    public static let keychainService = "com.anthony.Attic"

    /// The File Provider domain every account uses. One server per device.
    public static let domainIdentifier = "attic"

    public static var defaults: UserDefaults {
        UserDefaults(suiteName: self.identifier) ?? .standard
    }

    /// The shared container: the account file, the refresh lock and the sync state.
    public static var containerURL: URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: self.identifier) {
            return url
        }
        // Unsigned builds (tests, CI) have no group container.
        let url = FileManager.default.temporaryDirectory.appending(path: "AtticGroup", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
