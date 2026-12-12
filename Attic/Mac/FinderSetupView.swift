import AtticKit
import ServiceManagement
import SwiftUI

/// "Add Attic to Finder": where files appear, and whether they download ahead.
struct FinderSetupView: View {
    var onBack: () -> Void
    var onFinish: () -> Void

    @Environment(AppModel.self) private var model
    @AppStorage("keepDownloaded", store: AppGroup.defaults) private var keepDownloaded = false
    @AppStorage("showsMenuBarIcon") private var showsMenuBarIcon = true
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var isAdding = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Add Attic to Finder")
                    .font(.largeTitle.bold())
                Text("Your files appear under Locations. They stay on your server and download when you open them.")
                    .foregroundStyle(.secondary)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    Text("New files and folders:").font(.headline)
                    Picker("New files and folders:", selection: self.$keepDownloaded) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Online only (recommended)")
                            Text("Takes no space until you open a file. Mac frees space on its own when needed.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(false)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Always keep downloaded")
                            Text("Works offline. Uses space on this Mac.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(true)
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Open Attic at login", isOn: self.$openAtLogin)
                    .onChange(of: self.openAtLogin) { _, on in self.setOpenAtLogin(on) }
                Toggle("Show Attic in the menu bar", isOn: self.$showsMenuBarIcon)
            }

            Text("If macOS asks, allow Attic under System Settings › General › Login Items & Extensions.")
                .font(.callout)
                .foregroundStyle(.secondary)

            if let error {
                Text(error).foregroundStyle(.red).font(.callout)
            }

            HStack {
                Button("Back", action: self.onBack)
                Spacer()
                if self.isAdding { ProgressView().controlSize(.small) }
                Button("Add to Finder", action: self.add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(self.isAdding)
            }
        }
    }

    private func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func add() {
        self.isAdding = true
        Task {
            defer { self.isAdding = false }
            do {
                try await self.model.domains.add()
                if let url = await self.model.domains.rootURL() {
                    NSWorkspace.shared.open(url)
                }
                self.onFinish()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
