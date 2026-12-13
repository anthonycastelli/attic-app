import AppKit

final class MacAppDelegate: NSObject, NSApplicationDelegate {
    /// The menu bar keeps Attic running after its windows close.
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }

    func applicationDidFinishLaunching(_: Notification) {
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
