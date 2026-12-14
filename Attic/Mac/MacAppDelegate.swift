import AppKit
import AtticKit
import UserNotifications

final class MacAppDelegate: NSObject, NSApplicationDelegate {
    private var windowObservers: [NSObjectProtocol] = []

    /// The menu bar keeps Attic running after its windows close.
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }

    func applicationDidFinishLaunching(_: Notification) {
        // Attic is a menu bar app (LSUIElement), and macOS won't bring an accessory app's
        // window forward or make it key: Settings opened behind other apps and stayed
        // greyed out when clicked. So Attic is a regular app (Dock icon, app menu) while
        // Settings or Welcome is open, and goes back to the menu bar alone when they close.
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification] {
            self.windowObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { AppWindows.updateActivationPolicy() }
            })
        }
        self.windowObservers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let closing = note.object as? NSWindow
            MainActor.assumeIsolated { AppWindows.updateActivationPolicy(closing: closing) }
        })

        // Copy Attic Link in Finder says it's done with a notification, and Activity posts
        // what others did. macOS asks only once.
        ActivityAlerts.shared.install()
        if AccountStore().load() != nil { MacNotifications.requestAuthorization() }
        // Remove Download on a file that was open (Finder's preview) finishes once it closes.
        QueuedEvictions.start()

        #if DEBUG
            if let folder = SnapshotMode.folder {
                Task {
                    await SnapshotMode.run(into: folder)
                    NSApp.terminate(nil)
                }
            }
        #endif
    }
}

/// Bringing Attic's own windows (Settings, Welcome) forward from the menu bar.
@MainActor
enum AppWindows {
    /// SwiftUI's identifier for the `Settings` scene's window.
    static let settingsIdentifier = "com_apple_SwiftUI_Settings_window"

    /// Call around opening a window from the menu bar: become a regular app first so the
    /// window can come forward, open it, then activate and make it key on the next turn of
    /// the run loop, once SwiftUI has created it.
    static func present(_ matches: @escaping (NSWindow) -> Bool, open: () -> Void) {
        NSApp.setActivationPolicy(.regular)
        open()
        DispatchQueue.main.async {
            NSApp.activate()
            NSApp.windows.first(where: matches)?.makeKeyAndOrderFront(nil)
        }
    }

    /// Regular while any of Attic's own windows is on screen, the menu bar alone otherwise.
    static func updateActivationPolicy(closing: NSWindow? = nil) {
        let hasWindow = NSApp.windows.contains { window in
            window !== closing && window.isVisible && Self.isAppWindow(window)
        }
        let policy: NSApplication.ActivationPolicy = hasWindow ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
        }
    }

    /// A titled document-style window, not the menu bar's panel, a menu or a tooltip.
    private static func isAppWindow(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.styleMask.contains(.titled) && window.canBecomeMain
    }
}

enum MacNotifications {
    /// Asks to post notifications, such as Finder's "Link copied" and Activity. Does nothing
    /// once answered.
    static func requestAuthorization() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }
}
