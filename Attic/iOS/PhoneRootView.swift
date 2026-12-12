import AtticKit
import SwiftUI

/// The iPhone app: welcome and sign-in, a one-time setup, then four tabs.
struct PhoneRootView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("phone.didFinishSetup") private var didFinishSetup = false

    var body: some View {
        Group {
            switch self.model.phase {
            case .signedOut:
                PhoneWelcomeView()
            case .signedIn where !self.didFinishSetup:
                PhoneSetupView { self.didFinishSetup = true }
            case .signedIn:
                PhoneTabsView()
            }
        }
        .onChange(of: self.model.phase) { _, phase in
            if phase == .signedOut { self.didFinishSetup = false }
        }
    }
}

struct PhoneTabsView: View {
    var body: some View {
        TabView {
            Tab("Files", systemImage: "folder") { FilesTab() }
            Tab("Shared", systemImage: "person.2") { SharedTab() }
            Tab("Activity", systemImage: "clock") { ActivityTab() }
            Tab("Account", systemImage: "person.crop.circle") { AccountTab() }
        }
    }
}
