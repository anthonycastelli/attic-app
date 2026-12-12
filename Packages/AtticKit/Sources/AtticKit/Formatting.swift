import AtticAPI
import Foundation

public extension Int64 {
    /// "2.4 MB", the way Finder writes sizes.
    var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}

public extension UserDTO {
    /// "120 GB of 200 GB used", or just "120 GB used" without a quota.
    var usageSummary: String {
        if let quota = self.quotaBytes {
            String(localized: "\(self.usedBytes.formattedFileSize) of \(quota.formattedFileSize) used")
        } else {
            String(localized: "\(self.usedBytes.formattedFileSize) used")
        }
    }
}

public extension Route {
    /// "At home", "Away from home", "Offline", as the menu bar and Settings say it.
    var label: String {
        switch self {
        case .home: String(localized: "At home")
        case .away: String(localized: "Away from home")
        case .offline: String(localized: "Offline")
        }
    }
}

public enum DeviceName {
    /// "Alex's MacBook Pro" on a Mac, the device's model name on iOS (iOS no longer
    /// gives apps the name people chose).
    public static var current: String {
        #if os(macOS)
            Host.current().localizedName ?? "Mac"
        #else
            ProcessInfo.processInfo.hostName.isEmpty ? "iPhone" : ProcessInfo.processInfo.hostName
        #endif
    }
}
