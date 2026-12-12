import AppKit

final class MacAppDelegate: NSObject, NSApplicationDelegate {
    /// The menu bar keeps Attic running after its windows close.
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }
}
