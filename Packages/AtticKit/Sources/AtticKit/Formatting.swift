import AtticAPI
import Foundation
#if os(macOS)
    import SystemConfiguration
#endif

public extension Int64 {
    /// "2.4 MB", the way Finder writes sizes.
    var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}

public extension UserDTO {
    /// "120 GB of 200 GB used", or just "120 GB used" without a quota.
    var usageSummary: String {
        // The total is the quota, or the server's disk for someone without one.
        if let total = self.storageTotalBytes {
            String(localized: "\(self.usedBytes.formattedFileSize) of \(total.formattedFileSize) used", bundle: .module)
        } else {
            String(localized: "\(self.usedBytes.formattedFileSize) used", bundle: .module)
        }
    }
}

public extension Route {
    /// "At home", "Away from home", "Offline", as the menu bar and Settings say it.
    var label: String {
        switch self {
        case .home: String(localized: "At home", bundle: .module)
        case .away: String(localized: "Away from home", bundle: .module)
        case .offline: String(localized: "Offline", bundle: .module)
        }
    }
}

public enum DeviceName {
    /// "Alex's MacBook Pro" on a Mac, the device's model name on iOS (iOS no longer
    /// gives apps the name people chose).
    public static var current: String {
        #if os(macOS)
            // The name in Sharing settings, read locally (Host.current() can wait on DNS).
            (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
        #else
            // Not ProcessInfo.hostName: it looks the name up on the network and can block
            // for many seconds.
            Self.modelName
        #endif
    }

    #if !os(macOS)
        /// "iPhone" or "iPad", from the hardware identifier ("iPhone17,1", "iPad16,3").
        private static var modelName: String {
            var info = utsname()
            uname(&info)
            let machine = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
            let identifier = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine
            return identifier.hasPrefix("iPad") ? "iPad" : "iPhone"
        }
    #endif
}
