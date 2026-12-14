import AtticKit
import FileProvider
import Foundation

/// Finishes Remove Download for files that were open when it ran. Finder's preview holds a
/// selected video open, and macOS won't free an open file, so the action queues it and
/// this frees it once the preview lets go. Runs for as long as the menu bar app does.
@MainActor
enum QueuedEvictions {
    private static var task: Task<Void, Never>?

    static func start() {
        guard self.task == nil else { return }
        self.task = Task {
            while !Task.isCancelled {
                await self.drain()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private static func drain() async {
        let queued = DownloadPolicy.queuedEvictions()
        guard !queued.isEmpty else { return }
        guard let root = AccountStore().load()?.rootItemID,
              let manager = NSFileProviderManager(for: NSFileProviderDomain(
                  identifier: NSFileProviderDomainIdentifier(AppGroup.domainIdentifier), displayName: "Attic",
              ))
        else { return }
        let identifiers = ItemIdentifiers(rootID: root)
        for id in queued {
            do {
                try await manager.evictItem(identifier: identifiers.identifier(for: id))
                DownloadPolicy.finishEviction(id)
            } catch where DownloadPolicy.isFileOpen(error) {
                // Still open: try again on the next pass.
            } catch {
                // Gone, already freed, or kept again: nothing left to do.
                DownloadPolicy.finishEviction(id)
            }
        }
    }
}
