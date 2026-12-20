import AtticKit
import AtticUI
import SwiftUI

/// The menu bar icon: a box, with an arrow while transferring and crossed out when the
/// server can't be reached.
struct MenuBarIcon: View {
    let route: Route
    let isSignedIn: Bool

    var body: some View {
        // The Attic mark as a template image, dimmed while the server can't be reached.
        Image(.menuBarMark)
            .opacity(self.isSignedIn && self.route == .offline ? 0.4 : 1)
            .accessibilityLabel(Text(self.isSignedIn && self.route == .offline ? "Attic, offline" : "Attic"))
    }
}

/// The menu bar window from the mockup: the server and connection, recent activity with the
/// files moving now at the top, each with its own bar, and Open Folder, Pause Sync and Settings.
struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    private var updates = UpdateNotices.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let account = self.model.account, self.model.phase == .signedIn {
                self.header(account)
                if self.updates.appUpdate != nil || self.updates.serverUpdate != nil {
                    Divider()
                    UpdateRows()
                }
                if !self.model.sync.activity.isEmpty || !self.model.sync.transfers.isEmpty {
                    Divider()
                    self.recentActivity
                }
                Divider()
                self.actions
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Attic isn't set up yet.").font(.headline)
                    if let reason = self.model.signedOutReason {
                        Text(reason).font(.callout).foregroundStyle(.secondary)
                    }
                    Button(self.model.signedOutReason == nil ? "Set Up Attic…" : "Sign In…") {
                        self.showWelcome()
                    }
                    Divider()
                    Button("Quit Attic") { NSApp.terminate(nil) }
                        .buttonStyle(.borderless)
                }
                .padding(14)
            }
        }
        .frame(width: 320)
        .task {
            self.model.sync.startUpdating()
            await self.model.refreshAccount()
        }
        .onDisappear { self.model.sync.stopUpdating() }
    }

    private func showWelcome() {
        AppWindows.present({ $0.identifier?.rawValue.hasPrefix(WindowID.welcome) == true }) {
            self.openWindow(id: WindowID.welcome)
        }
    }

    private func header(_ account: ServerAccount) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.serverName).font(.headline)
                    Text(self.statusLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: self.model.route.isHome ? "house.fill" : self.model.route == .offline ? "wifi.slash" : "globe")
                    .foregroundStyle(.secondary)
                    .help(self.model.route.label)
            }
            QuotaBar(user: account.user)
            if self.model.differentServerHost != nil {
                Button("Sign In Again…") {
                    Task {
                        await self.model.signInAgain()
                        self.showWelcome()
                    }
                }
            }
        }
        .padding(14)
    }

    private var statusLine: String {
        if self.model.sync.isPaused { return String(localized: "Paused") }
        if let upload = self.model.sync.transfer(.upload) {
            let files = upload.remainingFiles ?? 0
            return files > 0
                ? String(localized: "Uploading \(files) files · \(self.model.route.label)")
                : String(localized: "Uploading · \(self.model.route.label)")
        }
        if let download = self.model.sync.transfer(.download) {
            let files = download.remainingFiles ?? 0
            return files > 0
                ? String(localized: "Downloading \(files) files · \(self.model.route.label)")
                : String(localized: "Downloading · \(self.model.route.label)")
        }
        if let host = self.model.differentServerHost { return String(localized: "A different server is answering at \(host)") }
        if self.model.route == .offline { return String(localized: "Can't reach your server") }
        return String(localized: "Up to date · \(self.model.route.label)")
    }

    private var recentActivity: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recent Activity")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(self.model.sync.transfers) { summary in
                ForEach(summary.files) { file in
                    TransferringFileRow(file: file)
                }
                MoreTransfersRow(summary: summary)
            }
            ForEach(self.model.sync.activity) { entry in
                HStack(spacing: 8) {
                    Image(systemName: entry.kind.symbol)
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.name).lineLimit(1).truncationMode(.middle)
                        Text("\(entry.kind.label) · \(entry.at, format: .relative(presentation: .named))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(14)
    }

    private var actions: some View {
        HStack {
            Button("Open Folder", systemImage: "folder") { self.openFolder() }
                .help("Open Attic in Finder")
            Spacer()
            Button(self.model.sync.isPaused ? "Resume Sync" : "Pause Sync",
                   systemImage: self.model.sync.isPaused ? "play.circle" : "pause.circle")
            {
                Task { await self.model.sync.setPaused(!self.model.sync.isPaused) }
            }
            .help(self.model.sync.isPaused ? "Resume syncing" : "Pause syncing until you resume")
            .contentTransition(.symbolEffect(.replace))
            Spacer()
            Menu {
                Button("Settings…") {
                    AppWindows.present({ $0.identifier?.rawValue == AppWindows.settingsIdentifier }) {
                        self.openSettings()
                    }
                }
                .keyboardShortcut(",")
                Button("Sign Out…") { self.confirmSignOut() }
                Divider()
                Button("Quit Attic") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .help("Settings, Sign Out and Quit")
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .buttonStyle(.borderless)
        .labelStyle(.iconOnly)
        .padding(14)
    }

    private func openFolder() {
        Task { await self.model.domains.openRootFolder() }
    }

    /// An alert rather than a confirmation dialog: the menu bar window closes as soon as
    /// another window takes focus, and a dialog would close with it.
    private func confirmSignOut() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Sign out of Attic on this Mac?")
        alert.informativeText = String(localized: "Attic leaves Finder. Your files stay on your server. Any that hadn't uploaded yet are kept in a folder on this Mac, which Finder opens.")
        alert.addButton(withTitle: String(localized: "Sign Out"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.first?.hasDestructiveAction = true
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { await self.model.signOut() }
    }
}

/// New versions of Attic, in the menu bar panel: the app (download it) and, for admins,
/// the server (install it from Server › Update on the web).
struct UpdateRows: View {
    private var updates = UpdateNotices.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let app = self.updates.appUpdate {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "arrow.down.app")
                        .foregroundStyle(.tint)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Attic \(app.version) is available")
                        if case let .failed(message) = self.updates.download {
                            Text("Couldn't download it: \(message)").font(.caption).foregroundStyle(.red)
                        } else {
                            Text("You have \(UpdateNotices.appVersion).").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if self.updates.download == .downloading {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(app.macDownload == nil ? "View…" : "Update…") {
                            Task { await self.updates.updateApp() }
                        }
                        .help(app.macDownload == nil ? "Open the release on GitHub" : "Download the new version and open it")
                    }
                }
            }
            if let server = self.updates.serverUpdate {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "server.rack")
                        .foregroundStyle(.tint)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Your server can update to \(server.version)")
                        Text("Install it from Attic on the web.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open…") { self.updates.openServerUpdatePage() }
                        .help("Open Server › Update in your browser")
                }
            }
        }
        .padding(14)
    }
}

extension ActivityLog.Kind {
    var symbol: String {
        switch self {
        case .uploaded: "arrow.up.circle"
        case .downloaded: "arrow.down.circle"
        case .conflict: "exclamationmark.triangle"
        case .linkCopied: "link"
        case .created: "folder.badge.plus"
        case .renamed: "pencil"
        case .moved: "folder"
        case .deleted: "trash"
        }
    }

    var label: String {
        switch self {
        case .uploaded: String(localized: "Uploaded")
        case .downloaded: String(localized: "Downloaded")
        case .conflict: String(localized: "Kept both versions")
        case .linkCopied: String(localized: "Link copied")
        case .created: String(localized: "Created")
        case .renamed: String(localized: "Renamed")
        case .moved: String(localized: "Moved")
        case .deleted: String(localized: "Moved to Trash")
        }
    }
}

#if DEBUG
    import AtticSampleData

    #Preview("Menu bar") {
        MenuBarView()
            .environment(PreviewData.model)
    }

    #Preview("Menu bar, signed out") {
        MenuBarView()
            .environment(PreviewData.signedOut)
    }

    #Preview("Icon") {
        HStack(spacing: 16) {
            MenuBarIcon(route: .home(SampleData.account.lanURL!), isSignedIn: true)
            MenuBarIcon(route: .away(SampleData.account.remoteURL!), isSignedIn: true)
            MenuBarIcon(route: .offline, isSignedIn: true)
            MenuBarIcon(route: .offline, isSignedIn: false)
        }
        .padding()
    }
#endif
