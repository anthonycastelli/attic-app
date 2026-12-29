#if DEBUG
    import AppKit
    import AtticAPI
    import AtticKit
    import HouseKit
    import SwiftUI

    /// Debug builds only: `Attic -snapshots <folder> [-snapshotServer http://127.0.0.1:8080]`
    /// renders every Mac surface to PNG, light and dark, then quits. It signs in to a dev
    /// server for this run only (nothing reaches the Keychain), so a design review can
    /// capture the app without Screen Recording access or touching a real install.
    enum SnapshotMode {
        static var folder: URL? {
            let args = CommandLine.arguments
            guard let index = args.firstIndex(of: "-snapshots"), args.indices.contains(index + 1) else { return nil }
            return URL(filePath: args[index + 1], directoryHint: .isDirectory)
        }

        static var server: URL {
            let args = CommandLine.arguments
            if let index = args.firstIndex(of: "-snapshotServer"), args.indices.contains(index + 1),
               let url = URL(string: args[index + 1]) { return url }
            return URL(string: "http://127.0.0.1:8080")!
        }

        static func run(into folder: URL) async {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let signedOut = AppModel(snapshotClient: nil, account: nil)
            let probe = try? await AtticClient.probe(self.server)

            // Welcome, step by step.
            await self.render("mac-welcome-connect", WelcomeView(), model: signedOut, into: folder, settle: 5)
            let signIn = SignInModel()
            if let probe { signIn.connect(to: probe) }
            await self.render("mac-welcome-signin", WelcomeView(step: .signIn, signIn: signIn), model: signedOut, into: folder)
            let join = SignInModel()
            if let probe { join.connect(to: probe) }
            join.inviteCode = "ABCD-EFGH"
            await self.render("mac-welcome-join", WelcomeView(step: .signIn, signIn: join), model: signedOut, into: folder)
            await self.render("mac-welcome-network", WelcomeView(step: .network), model: signedOut, into: folder)
            await self.render("mac-welcome-finder", WelcomeView(step: .finder), model: signedOut, into: folder)
            await self.render("mac-menubar-signedout", MenuBarView(), model: signedOut, into: folder)
            await self.renderTransfers(into: folder)
            await self.renderUpdates(into: folder)

            // Signed in, as the dev server's owner.
            guard let (client, account) = await self.signIn() else {
                print("snapshots: couldn't sign in to \(self.server)")
                return
            }
            let model = AppModel(snapshotClient: client, account: account)
            await self.render("mac-menubar", MenuBarView(), model: model, into: folder)
            for category in SettingsCategory.allCases {
                await self.render("mac-settings-\(category.rawValue)", SettingsPane(category) {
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
                .formStyle(.grouped)
                .frame(width: 560), model: model, into: folder, settle: 2)
            }
            await self.render("mac-invite-sheet", InviteSheet { _ in nil }, model: model, into: folder)
            if let created = try? await client.adminCreateUser(AdminCreateUserRequest(
                username: "snap\(Int.random(in: 1000 ... 9999))", displayName: "Morgan Smith",
            )) {
                let invite = InviteDetails(user: created.user, code: created.inviteCode, url: created.inviteURL)
                await self.render("mac-invite-ready", InviteLinkSheet(invite: invite), model: model, into: folder)
            }
        }

        /// The menu bar while a project syncs, from a sample snapshot written where the File
        /// Provider writes it (this Debug app's own group container), so the app's real
        /// reading path draws it. Needs no server.
        private static func renderTransfers(into folder: URL) async {
            let url = TransferSnapshot.defaultURL
            let writer = Task {
                while !Task.isCancelled {
                    let snapshot = TransferSnapshot(
                        files: [
                            .init(direction: .upload, name: "Kitchen remodel walkthrough.mov", completedBytes: 310_000_000, totalBytes: 712_000_000, startedAt: .now, bytesPerSecond: 3_000_000),
                            .init(direction: .upload, name: "Package.resolved", completedBytes: 6000, totalBytes: 8000, startedAt: .now),
                            .init(direction: .upload, name: "AtticClient.swift", completedBytes: 9000, totalBytes: 24000, startedAt: .now),
                            .init(direction: .download, name: "Taxes 2025.pdf", completedBytes: 1_200_000, totalBytes: 4_000_000, startedAt: .now, bytesPerSecond: 100_000),
                        ],
                        uploads: .init(active: 14, finished: 398, completedBytes: 341_000_000, totalBytes: 790_000_000, bytesPerSecond: 3_000_000),
                        downloads: .init(active: 1, completedBytes: 1_200_000, totalBytes: 4_000_000),
                    )
                    try? JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            await self.render("mac-menubar-transfers", MenuBarView(), model: PreviewData.model, into: folder, settle: 2)
            writer.cancel()
            try? FileManager.default.removeItem(at: url)
        }

        /// A new app release with a Mac download, and a server update for the admin.
        private static func renderUpdates(into folder: URL) async {
            let updates = UpdateNotices.shared
            let release = URL(string: "https://github.com/anthonycastelli/attic-app/releases/tag/v0.3.0")!
            updates.showForSnapshot(
                app: AppRelease(version: "0.3.0", url: release, assets: [
                    .init(name: "Attic-0.3.0.dmg", downloadURL: release, size: 24_000_000),
                ]),
                server: ServerRelease(version: "0.3.0"),
                page: URL(string: "http://intersect.local:8080/server/update"),
            )
            await self.render("mac-menubar-updates", MenuBarView(), model: PreviewData.model, into: folder)
            updates.showForSnapshot(app: nil, server: nil, page: nil)
        }

        /// Signs in for this run only: the tokens stay in memory.
        private static func signIn() async -> (AtticClient, ServerAccount)? {
            var request = URLRequest(url: self.server.appending(path: Endpoint.login))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            // The dev server's seeded owner and its published dev password (see /_dev).
            request.httpBody = try? AtticJSON.makeEncoder().encode(LoginRequest(
                username: "alex", password: "attic-dev-password", deviceName: "Snapshots", platform: .macOS,
            ))
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  let tokens = try? AtticJSON.makeDecoder().decode(TokenResponse.self, from: data),
                  let info = try? await AtticClient.probe(self.server).info
            else { return nil }
            var account = ServerAccount(
                serverID: info.serverID, serverName: info.name, lanURL: self.server, remoteURL: nil,
                certificatePin: nil, deviceID: tokens.deviceID, user: tokens.user, homeWebURL: self.server,
            )
            account.features = info.features
            let store = AccountStore(directory: FileManager.default.temporaryDirectory)
            return (AtticClient(account: account, store: store, initialTokens: tokens), account)
        }

        private static func render(_ name: String, _ view: some View, model: AppModel, into folder: URL, settle: Double = 1) async {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let root = view
                    .environment(model)
                    .houseOnTint(Color(.brandOnAccent))
                    .background(Color(nsColor: .windowBackgroundColor))
                let host = NSHostingView(rootView: root)
                let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 600, height: 400),
                                      styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                window.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(settle))
                let size = host.fittingSize
                window.setContentSize(size)
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(300))
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: rep)
                let url = folder.appending(path: "\(name)-\(suffix).png")
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
                window.orderOut(nil)
                print("snapshots: \(url.lastPathComponent) \(Int(size.width))x\(Int(size.height))")
            }
        }
    }
#endif
