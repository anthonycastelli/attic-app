import HouseKit
import SwiftUI

/// The panes of Attic's Settings, in the mockup's order.
enum SettingsCategory: String, CaseIterable, Identifiable, SettingsItem {
    case general
    case account
    case notifications
    case finder
    case sync
    case network
    case admin

    var id: String { self.rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .general: "General"
        case .account: "Account"
        case .notifications: "Notifications"
        case .finder: "Finder"
        case .sync: "Sync"
        case .network: "Network"
        case .admin: "Admin"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .account: "person.crop.circle"
        case .notifications: "bell.badge"
        case .finder: "contextualmenu.and.cursorarrow"
        case .sync: "arrow.triangle.2.circlepath"
        case .network: "network"
        case .admin: "person.2.badge.gearshape"
        }
    }

    var summary: LocalizedStringResource {
        switch self {
        case .general: "How Attic starts and where it shows up."
        case .account: "Who you're signed in as, your storage, and the devices signed in to your account."
        case .notifications: "Choose what Attic notifies you about on this device."
        case .finder: "Choose what appears when you right-click something in Attic."
        case .sync: "Whether files take space on this device, and pausing sync."
        case .network: "How this device reaches your server at home and away."
        case .admin: "People, storage and links across the whole server."
        }
    }

    /// Admin only for admins; Finder only on a Mac.
    static func sections(isAdmin: Bool) -> [SettingsSection<SettingsCategory>] {
        var items: [SettingsCategory] = [.general, .account, .notifications]
        #if os(macOS)
            items.append(.finder)
        #endif
        items += [.sync, .network]
        if isAdmin { items.append(.admin) }
        return [SettingsSection("main", items: items)]
    }
}
