import AtticAPI
import AtticKit
import SwiftUI
import UserNotifications
#if os(iOS)
    import UIKit
#endif

/// "Notifications": a switch for each type and one for sounds, and where to turn them on
/// when the system says no.
struct NotificationsPane: View {
    @Environment(AppModel.self) private var model
    @State private var isOn: [NotificationType: Bool] = Dictionary(uniqueKeysWithValues: NotificationType.allCases.map { ($0, $0.isOn()) })
    @State private var playsSounds = NotificationSettings.playsSounds()
    @State private var status: UNAuthorizationStatus?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if self.status == .denied {
                Section {
                    Button("Turn On in Settings") {
                        if let url = Self.settingsURL { self.openURL(url) }
                    }
                } footer: {
                    Text("Notifications are off for Attic in Settings.")
                }
            }
            Group {
                if self.model.account?.supports(.notifications) == true {
                    Section {
                        self.row(.comments, "Comments", "When someone comments on your files.")
                        self.row(.mentions, "Mentions", "When someone mentions you in a comment.")
                        self.row(.addedFiles, "Files added", "When someone adds files to a folder you share.")
                        self.row(.fileRequests, "File requests", "When someone sends files to your request.")
                    } header: {
                        Text("Activity")
                    } footer: {
                        Text(Self.activityFooter)
                    }
                    Section {
                        Toggle("Play sounds", isOn: Binding(get: { self.playsSounds }, set: { on in
                            self.playsSounds = on
                            NotificationSettings.setPlaysSounds(on)
                        }))
                    } footer: {
                        Text("Mentions and file requests play a sound. Everything else arrives quietly.")
                    }
                }
                Section("Attic") {
                    self.row(.linkCopied, "Link copied", Self.linkCopiedDetail)
                    self.row(.updates, "Updates", "When there's a new version of Attic.")
                }
            }
            .disabled(self.status == .denied)
        }
        // Coming back from Settings may have changed the answer.
        .task(id: self.scenePhase) { await self.refresh() }
    }

    private func row(_ type: NotificationType, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        Toggle(isOn: Binding(get: { self.isOn[type] ?? true }, set: { on in
            self.isOn[type] = on
            type.setOn(on)
            Task {
                if on { await self.askIfNeeded() }
                if NotificationType.activity.contains(type) {
                    await ActivityAlerts.shared.settingsChanged(self.model.client)
                }
            }
        })) {
            Text(title)
            Text(detail)
        }
    }

    private static var activityFooter: LocalizedStringKey {
        #if os(macOS)
            "Whatever you turn off still shows in Activity on the web."
        #else
            "Whatever you turn off still shows in the Activity tab. iOS decides when Attic can check, so notifications can arrive late."
        #endif
    }

    private static var linkCopiedDetail: LocalizedStringKey {
        #if os(macOS)
            "When you copy an Attic link in Finder."
        #else
            "When you copy an Attic link in Files."
        #endif
    }

    private func refresh() async {
        self.status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func askIfNeeded() async {
        await self.refresh()
        if self.status == .notDetermined {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
            await self.refresh()
        }
    }

    private static var settingsURL: URL? {
        #if os(macOS)
            URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")")
        #else
            URL(string: UIApplication.openNotificationSettingsURLString)
        #endif
    }
}

#if DEBUG
    #Preview {
        Form { NotificationsPane() }
            .formStyle(.grouped)
            .environment(PreviewData.model)
    }
#endif
