import AppKit
import AtticAPI
import AtticKit
import FileProvider
import SwiftUI

/// What this Mac keeps downloaded, item by item: what Keep Downloaded in Finder set, to
/// see in one place, stop keeping, or add to.
struct KeptDownloadsSection: View {
    @Environment(AppModel.self) private var model
    @State private var items: [ItemDTO] = []
    @State private var loaded = false
    @State private var failure: String?

    var body: some View {
        Section {
            if self.loaded, self.items.isEmpty {
                Text("Nothing yet. Choose Keep Downloaded on a file or folder in Finder, or add one here.")
                    .foregroundStyle(.secondary)
            }
            ForEach(self.items) { item in
                HStack(spacing: 10) {
                    Image(systemName: item.kind == .folder ? "folder.fill" : "doc")
                        .foregroundStyle(item.kind == .folder ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .frame(width: 20)
                        .accessibilityHidden(true)
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if item.kind == .file {
                        Text(item.size.formattedFileSize).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Button("Stop Keeping") { Task { await self.stopKeeping(item) } }
                }
            }
            HStack {
                if let failure { Text(failure).font(.caption).foregroundStyle(.red) }
                Spacer()
                Button("Keep Downloaded…") { Task { await self.add() } }
            }
        } header: {
            Text("Kept on This Mac")
        } footer: {
            Text("These download ahead and work offline, whatever the setting above. Stop keeping one and it frees its space; it stays in Attic and downloads again when opened.")
        }
        .task { await self.load() }
    }

    private var identifiers: ItemIdentifiers? {
        self.model.account?.rootItemID.map { ItemIdentifiers(rootID: $0) }
    }

    private var manager: NSFileProviderManager? {
        NSFileProviderManager(for: self.model.domains.domain)
    }

    private func load() async {
        guard let client = self.model.client else { return }
        var items: [ItemDTO] = []
        for id in DownloadPolicy.kept() {
            do {
                items.append(try await client.item(id))
            } catch let error as AtticClientError where error.status == 404 {
                // Deleted since: nothing left to keep.
                DownloadPolicy.set(nil, for: id)
            } catch {
                // Offline: show what's known when it's back.
            }
        }
        self.items = items.sorted { ($0.kind == .folder ? 0 : 1, $0.name.lowercased()) < ($1.kind == .folder ? 0 : 1, $1.name.lowercased()) }
        self.loaded = true
    }

    /// Back to the folder's setting, then frees the space, as Remove Download does.
    private func stopKeeping(_ item: ItemDTO) async {
        let keepsEverything = AppGroup.defaults.bool(forKey: "keepDownloaded")
        DownloadPolicy.set(keepsEverything ? .onDemand : nil, for: item.id)
        self.items.removeAll { $0.id == item.id }
        guard let found = self.manager, let identifiers = self.identifiers else { return }
        // Thread-safe, but not marked Sendable.
        nonisolated(unsafe) let manager = found
        try? await manager.signalEnumerator(for: .workingSet)
        // The system frees an item only once it has seen the new policy.
        for _ in 0..<10 {
            do {
                try await manager.evictItem(identifier: identifiers.identifier(for: item.id))
                return
            } catch where DownloadPolicy.isFileOpen(error) {
                DownloadPolicy.queueEviction(item.id)
                return
            } catch {
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// Picks a file or folder inside Attic in Finder's own panel, and keeps it downloaded.
    private func add() async {
        guard let found = self.manager, let identifiers = self.identifiers else { return }
        nonisolated(unsafe) let manager = found
        guard let root = try? await manager.getUserVisibleURL(for: .rootContainer) else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = root
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Keep Downloaded")
        panel.message = String(localized: "Choose files or folders in Attic to keep on this Mac.")
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        var added = false
        for url in panel.urls {
            guard let (identifier, domain) = try? await NSFileProviderManager.identifierForUserVisibleFile(at: url),
                  domain == self.model.domains.domain.identifier,
                  let id = identifiers.id(for: identifier)
            else {
                self.failure = String(localized: "\u{201C}\(url.lastPathComponent)\u{201D} isn't in Attic.")
                continue
            }
            DownloadPolicy.set(.keep, for: id)
            added = true
            try? await manager.requestDownloadForItem(withIdentifier: identifier)
        }
        if added {
            try? await manager.signalEnumerator(for: .workingSet)
            await self.load()
        }
    }
}

#if DEBUG
    #Preview {
        Form { KeptDownloadsSection() }
            .formStyle(.grouped)
            .environment(PreviewData.model)
    }
#endif
