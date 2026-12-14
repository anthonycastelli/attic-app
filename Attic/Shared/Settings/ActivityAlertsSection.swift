import SwiftUI
import UserNotifications
#if os(iOS)
    import UIKit
#endif

/// The switch for Activity notifications, and where to turn them on when the system says no.
struct ActivityAlertsSection: View {
    @AppStorage(ActivityAlerts.enabledKey) private var isOn = true
    @State private var status: UNAuthorizationStatus?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Section {
            Toggle("Activity Notifications", isOn: Binding(get: { self.isOn && self.status != .denied }, set: { on in
                self.isOn = on
                guard on else {
                    Task { await ActivityAlerts.shared.clearDelivered() }
                    return
                }
                Task { await self.askIfNeeded() }
            }))
            .disabled(self.status == .denied)
            if self.status == .denied {
                Button("Turn On in Settings") {
                    if let url = Self.settingsURL { self.openURL(url) }
                }
            }
        } header: {
            Text("Notifications")
        } footer: {
            Text(self.footer)
        }
        // Coming back from Settings may have changed the answer.
        .task(id: self.scenePhase) { await self.refresh() }
    }

    private var footer: LocalizedStringKey {
        if self.status == .denied {
            return "Notifications are off for Attic in Settings."
        }
        #if os(macOS)
            return "When someone adds files to a folder you share, comments on your files, mentions you, or sends files to your request."
        #else
            return "When someone adds files to a folder you share, comments, mentions you, or sends files to your request. iOS decides when Attic can check, so they can arrive late. Open Attic to see the latest."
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
        Form { ActivityAlertsSection() }
            .formStyle(.grouped)
    }
#endif
