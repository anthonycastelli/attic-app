import Foundation

/// The right-click actions Attic adds in Finder, and which ones the person has chosen to
/// show (Settings › Finder). Copy Attic Link is always shown.
public enum FinderAction: String, CaseIterable, Sendable, Identifiable {
    case copyLink = "com.anthony.Attic.action.copyLink"
    case privateLink = "com.anthony.Attic.action.privateLink"
    case shareWith = "com.anthony.Attic.action.shareWith"
    case viewOnAttic = "com.anthony.Attic.action.viewOnAttic"
    case fileInfo = "com.anthony.Attic.action.fileInfo"
    case versionHistory = "com.anthony.Attic.action.versionHistory"
    case keepDownloaded = "com.anthony.Attic.action.keepDownloaded"
    case removeDownload = "com.anthony.Attic.action.removeDownload"

    public var id: String { self.rawValue }

    /// The key an item's `userInfo` carries, so the menu's activation rule can read it.
    public var userInfoKey: String {
        switch self {
        case .copyLink: "showCopyLink"
        case .privateLink: "showPrivateLink"
        case .shareWith: "showShareWith"
        case .viewOnAttic: "showViewOnAttic"
        case .fileInfo: "showFileInfo"
        case .versionHistory: "showVersionHistory"
        case .keepDownloaded: "showKeepDownloaded"
        case .removeDownload: "showRemoveDownload"
        }
    }

    public var isAlwaysShown: Bool { self == .copyLink }

    public var title: String {
        switch self {
        case .copyLink: String(localized: "Copy Attic Link", bundle: .module)
        case .privateLink: String(localized: "Copy Private Link…", bundle: .module)
        case .shareWith: String(localized: "Share with…", bundle: .module)
        case .viewOnAttic: String(localized: "View on Attic", bundle: .module)
        case .fileInfo: String(localized: "File Info…", bundle: .module)
        case .versionHistory: String(localized: "Version History…", bundle: .module)
        case .keepDownloaded: String(localized: "Keep Downloaded", bundle: .module)
        case .removeDownload: String(localized: "Remove Download", bundle: .module)
        }
    }

    /// Version History is off by default: it stays in File Info and on the web.
    public var isShownByDefault: Bool { self != .versionHistory }

    public func isShown(defaults: UserDefaults = AppGroup.defaults) -> Bool {
        if self.isAlwaysShown { return true }
        return defaults.object(forKey: "finder.\(self.userInfoKey)") as? Bool ?? self.isShownByDefault
    }

    public func setShown(_ shown: Bool, defaults: UserDefaults = AppGroup.defaults) {
        defaults.set(shown, forKey: "finder.\(self.userInfoKey)")
    }
}
