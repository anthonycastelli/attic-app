import AtticAPI
import AtticKit
import AtticUI
import HouseKit
import SwiftUI

/// Attic's Settings, on a Mac in its own window and on iPhone as a sheet.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsScaffold(
            sections: SettingsCategory.sections(isAdmin: self.model.account?.user.role.isAdmin == true),
            close: self.onClose.map { SettingsCloseAction(action: $0) },
            subtitle: self.subtitle(for:),
        ) {
            #if os(iOS)
                Section {} footer: { SettingsVersionFooter() }
            #endif
        } pane: { category in
            SettingsPane(category) {
                switch category {
                case .general: GeneralSettings()
                case .account: AccountSettings()
                case .notifications: NotificationsPane()
                case .finder: FinderActionSettings()
                case .sync: SyncSettings()
                case .network: NetworkSettings()
                case .admin: AdminSettings()
                }
            }
        }
    }

    private var onClose: (() -> Void)? {
        #if os(iOS)
            { self.dismiss() }
        #else
            nil
        #endif
    }

    private func subtitle(for category: SettingsCategory) -> String? {
        switch category {
        case .account: self.model.account?.user.displayName
        case .network: self.model.route.label
        default: nil
        }
    }
}

struct GeneralSettings: View {
    #if os(macOS)
        @AppStorage("showsMenuBarIcon") private var showsMenuBarIcon = true
        @State private var openAtLogin = LoginItem.isEnabled
    #endif

    var body: some View {
        #if os(macOS)
            Section {
                Toggle("Open Attic at login", isOn: self.$openAtLogin)
                    .onChange(of: self.openAtLogin) { _, on in LoginItem.set(on) }
                Toggle("Show Attic in the menu bar", isOn: self.$showsMenuBarIcon)
            } footer: {
                Text("With the menu bar icon hidden, open Attic from Applications to see Settings.")
            }
        #endif
        Section {
            SettingsVersionFooter()
        }
    }
}

struct AccountSettings: View {
    @Environment(AppModel.self) private var model
    @State private var devices: [DeviceDTO] = []
    @State private var confirmingSignOut = false
    @State private var showingStorage = false
    /// Another device about to be signed out: it can't be undone from here, so it asks.
    @State private var signingOut: DeviceDTO?

    var body: some View {
        if let account = self.model.account {
            Section {
                LabeledContent("Name", value: account.user.displayName)
                LabeledContent("Username", value: account.user.username)
                LabeledContent("Server", value: account.serverName)
                QuotaBar(user: account.user)
                if account.supports(.storageReport) {
                    Button("Manage Storage…") { self.showingStorage = true }
                }
            }
            .sheet(isPresented: self.$showingStorage) {
                NavigationStack {
                    StorageView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { self.showingStorage = false }
                            }
                        }
                }
                .frame(minWidth: 520, minHeight: 560)
            }
            SignInMethodsSection()
            LinkExpirySection()
            Section("Devices") {
                ForEach(self.devices) { device in
                    HStack {
                        Image(systemName: device.platform.symbol)
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        VStack(alignment: .leading) {
                            Text(device.name)
                            Text(device.isCurrent ? String(localized: "This device") : device.lastSeenSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !device.isCurrent {
                            Button("Sign Out…") { self.signingOut = device }
                        }
                    }
                }
            }
            Section {
                Button("Sign Out of This Device…", role: .destructive) { self.confirmingSignOut = true }
            } footer: {
                Text("Removes Attic from Finder on this device. Your files stay on your server.")
            }
            .task { self.devices = (try? await self.model.client?.devices()) ?? [] }
            .confirmationDialog(
                "Sign out \(self.signingOut?.name ?? "")?",
                isPresented: Binding(get: { self.signingOut != nil }, set: { if !$0 { self.signingOut = nil } }),
                titleVisibility: .visible,
                presenting: self.signingOut,
            ) { device in
                Button("Sign Out", role: .destructive) { self.signOut(device) }
            } message: { _ in
                Text("It stops syncing until someone signs in on it again with the password.")
            }
            .confirmationDialog("Sign out of Attic on this device?", isPresented: self.$confirmingSignOut) {
                Button("Sign Out", role: .destructive) { Task { await self.model.signOut() } }
            } message: {
                #if os(macOS)
                    Text("Your files stay on your server. Any that hadn't uploaded yet are kept in a folder on this Mac, which Finder opens.")
                #else
                    Text("Your files stay on your server.")
                #endif
            }
        }
    }

    private func signOut(_ device: DeviceDTO) {
        Task {
            try? await self.model.client?.signOutDevice(device.id)
            self.devices.removeAll { $0.id == device.id }
        }
    }
}

struct SyncSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("keepDownloaded", store: AppGroup.defaults) private var keepDownloaded = false

    var body: some View {
        Section {
            Picker("New files and folders", selection: self.$keepDownloaded) {
                Text("Online only").tag(false)
                Text("Always keep downloaded").tag(true)
            }
            .onChange(of: self.keepDownloaded) {
                // The top folder carries the setting: report it again so the system sees it.
                if let root = self.model.account?.rootItemID { DownloadPolicy.markPending(root) }
                Task { await self.model.domains.signalChanges() }
            }
        } footer: {
            Text(self.keepDownloaded
                ? "Everything downloads ahead and works offline. Uses space on this device."
                : "Files take no space until you open them. The system frees space on its own when needed.")
        }
        #if os(macOS)
        Section {
            Toggle("Pause sync", isOn: Binding(
                get: { self.model.sync.isPaused },
                set: { paused in Task { await self.model.sync.setPaused(paused) } },
            ))
        } footer: {
            Text("While paused, files you've downloaded stay readable and changes wait until you resume.")
        }
        KeptDownloadsSection()
        #endif
    }
}

struct NetworkSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let account = self.model.account {
            Section("Connection") {
                LabeledContent("Now using", value: self.nowUsing)
                LabeledContent("Home address", value: account.lanURL?.host() ?? String(localized: "None"))
                LabeledContent("Away from home", value: account.remoteURL?.host() ?? String(localized: "Not set up"))
            }
            Section {
                LabeledContent("Server certificate") {
                    if let pin = account.certificatePin {
                        Text(CertificateTrust.displayFingerprint(pin))
                            .monospaced()
                            .textSelection(.enabled)
                    } else {
                        Text("Verified")
                    }
                }
            } header: {
                Text("Security")
            } footer: {
                Text("Attic checks your server's certificate on every connection. At home it must match the one this device saw when you signed in.")
            }
        }
    }

    private var nowUsing: String {
        switch self.model.route {
        case let .home(url): "\(self.model.route.label) · \(url.host() ?? "")"
        case let .away(url): "\(self.model.route.label) · \(url.host() ?? "")"
        case .offline: self.model.route.label
        }
    }
}

extension DevicePlatform {
    var symbol: String {
        switch self {
        case .macOS: "laptopcomputer"
        case .iOS: "iphone"
        case .web: "globe"
        case .mcp: "sparkles"
        case .other: "questionmark.circle"
        }
    }
}

extension DeviceDTO {
    var lastSeenSummary: String {
        guard let lastSeenAt else { return String(localized: "Never used") }
        return String(localized: "Last used \(lastSeenAt.formatted(.relative(presentation: .named)))")
    }
}

#if DEBUG
    #Preview("Settings") {
        SettingsView()
            .environment(PreviewData.model)
    }

    #Preview("General") {
        Form { GeneralSettings() }
            .formStyle(.grouped)
    }

    #Preview("Account") {
        Form { AccountSettings() }
            .formStyle(.grouped)
            .environment(PreviewData.model)
    }

    #Preview("Sync") {
        Form { SyncSettings() }
            .formStyle(.grouped)
            .environment(PreviewData.model)
    }

    #Preview("Network") {
        Form { NetworkSettings() }
            .formStyle(.grouped)
            .environment(PreviewData.model)
    }
#endif
