import AtticKit
import SwiftUI
import UserNotifications

/// "Set Up Attic": what this iPhone does, once after signing in.
struct PhoneSetupView: View {
    @Environment(AppModel.self) private var model
    let onDone: () -> Void
    @State private var showInFiles = true
    @State private var notifications = false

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
                                Text("Shared folders and storage warnings").font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "bell") }
                    }
                } header: {
                    Text("On this \(DeviceName.current)")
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
        if self.notifications {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
        }
        self.onDone()
    }
}
