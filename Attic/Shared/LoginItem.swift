#if os(macOS)
    import ServiceManagement

    /// Opening Attic at login, through the system's Login Items.
    enum LoginItem {
        static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

        static func set(_ enabled: Bool) {
            if enabled {
                try? SMAppService.mainApp.register()
            } else {
                try? SMAppService.mainApp.unregister()
            }
        }
    }
#endif
