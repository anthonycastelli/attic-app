import AtticKit
import HouseKit
import SwiftUI

@main
struct AtticApp: App {
    @State private var model = AppModel()
    #if os(macOS)
        @NSApplicationDelegateAdaptor private var delegate: MacAppDelegate
        @AppStorage("showsMenuBarIcon") private var showsMenuBarIcon = true
    #else
        @Environment(\.scenePhase) private var scenePhase

        init() {
            // Background tasks must be registered before launch finishes.
            CameraUploads.registerBackgroundTask()
            ActivityAlerts.registerBackgroundTask()
            ActivityAlerts.shared.install()
        }
    #endif

    var body: some Scene {
        #if os(macOS)
            MenuBarExtra(isInserted: self.$showsMenuBarIcon) {
                MenuBarView()
                    .environment(self.model)
            } label: {
                MenuBarIcon(route: self.model.route, isSignedIn: self.model.phase == .signedIn)
            }
            .menuBarExtraStyle(.window)

            Window("Welcome to Attic", id: WindowID.welcome) {
                WelcomeView()
                    .environment(self.model)
            }
            .windowResizability(.contentSize)
            .windowStyle(.hiddenTitleBar)
            .defaultLaunchBehavior(self.model.phase == .signedOut ? .presented : .suppressed)

            Settings {
                SettingsView()
                    .environment(self.model)
                    .houseOnTint(Color(.brandOnAccent))
            }
            .houseSettingsWindow()
        #else
            WindowGroup {
                PhoneRootView()
                    .environment(self.model)
                    // Text on HouseKit's buttons: white on Dusk Indigo, Night Attic on
                    // Lamplight in dark mode, where white wouldn't read.
                    .houseOnTint(Color(.brandOnAccent))
                    .task { self.model.start() }
                    // Camera Uploads catches up whenever Attic opens, and asks iOS for
                    // time to carry on once it's in the background.
                    .onChange(of: self.scenePhase, initial: true) { _, phase in
                        switch phase {
                        case .active: CameraUploads.shared.backUp(client: self.model.client)
                        case .background:
                            CameraUploads.shared.scheduleBackground()
                            ActivityAlerts.scheduleBackground()
                        default: break
                        }
                    }
            }
        #endif
    }
}

enum WindowID {
    static let welcome = "welcome"
}
