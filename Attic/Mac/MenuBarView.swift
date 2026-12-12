import AtticKit
import AtticUI
import SwiftUI

/// The menu bar icon: a box, crossed out when the server can't be reached.
struct MenuBarIcon: View {
    let route: Route
    let isSignedIn: Bool

    var body: some View {
        Image(systemName: self.isSignedIn && self.route == .offline ? "shippingbox.and.arrow.backward" : "shippingbox")
            .accessibilityLabel(Text("Attic"))
    }
}

/// The menu bar window: which server, how it's connected, and quick actions.
struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let account = self.model.account, self.model.phase == .signedIn {
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.serverName).font(.headline)
                    Text(self.model.route.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                QuotaBar(user: account.user)
                Divider()
                HStack {
                    Button("Open Folder", systemImage: "folder") { self.openFolder() }
                    Spacer()
                    Button("Settings…", systemImage: "gearshape") {
                        NSApp.activate()
                        self.openSettings()
                    }
                }
                .buttonStyle(.borderless)
            } else {
                Text("Attic isn't set up yet.").font(.headline)
                Button("Set Up Attic…") {
                    NSApp.activate()
                    self.openWindow(id: WindowID.welcome)
                }
            }
            Divider()
            Button("Quit Attic") { NSApp.terminate(nil) }
                .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 300)
        .task { await self.model.refreshAccount() }
    }

    private func openFolder() {
        Task {
            if let url = await self.model.domains.rootURL() {
                NSWorkspace.shared.open(url)
            }
        }
    }
}
