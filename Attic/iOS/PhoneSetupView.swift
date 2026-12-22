import AtticKit
import SwiftUI
import UIKit
import UserNotifications

/// "Set Up Attic": what this iPhone does, once after signing in.
struct PhoneSetupView: View {
    @Environment(AppModel.self) private var model
    let onDone: () -> Void
    @State private var showInFiles = true
    @State private var notifications = false
    @State private var network = LocalNetworkAccess()
    @State private var isRequestingNetwork = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: self.$showInFiles) {
                        Label {
                            VStack(alignment: .leading) {
                                Text("Show in Files")
                                Text("Browse and save to Attic from any app").font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "folder") }
                    }
                    Toggle(isOn: self.$notifications) {
                        Label {
                            VStack(alignment: .leading) {
                                Text("Notifications")
                                Text("Shared folders, comments and mentions").font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "bell") }
                    }
                    HStack {
                        Label {
                            VStack(alignment: .leading) {
                                Text("Home Network")
                                Text(self.network.summary).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "network") }
                        Spacer()
                        switch self.network.state {
                        case .unknown:
                            Button("Allow") { self.isRequestingNetwork = true }
                        case .asking:
                            ProgressView()
                        case .denied:
                            Button("Settings") {
                                if let url = LocalNetworkAccess.settingsURL { UIApplication.shared.open(url) }
                            }
                        case .allowed:
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        case .notAtHome:
                            EmptyView()
                        }
                    }
                } header: {
                    Text("On this \(DeviceName.current)")
                } footer: {
                    Text("Files syncs straight from your server at home. iOS asks once; without it, Files can only use your public address, if you have one.")
                }
                if let account = self.model.account {
                    Section {
                        LabeledContent("At home", value: account.lanURL?.host() ?? "—")
                        LabeledContent("Away from home", value: account.remoteURL?.host() ?? "Not set up")
                    } header: {
                        Text("Connection")
                    } footer: {
                        Text("Attic switches automatically. Files sync directly at home.")
                    }
                }
            }
            .navigationTitle("Set Up Attic")
            .safeAreaInset(edge: .top) {
                if let name = self.model.account?.user.displayName {
                    Text("Signed in as \(name). Choose what this \(DeviceName.current) does.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                }
            }
            .task(id: self.isRequestingNetwork) {
                guard self.isRequestingNetwork else { return }
                await self.network.request(homeURL: self.model.account?.lanURL)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { Task { await self.finish() } }
                }
            }
        }
    }

    private func finish() async {
        if self.showInFiles {
            try? await self.model.domains.add()
        } else {
            await self.model.domains.removeAll()
        }
        // Files syncs in the background, where iOS can't ask: ask now if not asked yet.
        if self.showInFiles, self.network.state == .unknown {
            LocalNetworkAccess.triggerAlert()
        }
        UserDefaults.standard.set(self.notifications, forKey: ActivityAlerts.enabledKey)
        if self.notifications {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
        }
        self.onDone()
    }
}

#if DEBUG
    #Preview {
        PhoneSetupView(onDone: {})
            .environment(PreviewData.model)
    }
#endif
