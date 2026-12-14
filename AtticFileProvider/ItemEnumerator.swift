import AtticAPI
import AtticKit
import FileProvider

/// Lists a folder page by page, and reports changes for the working set.
///
/// Changes come from the server's change feed, reported through the working set: every
/// item this device has seen is in it, so folder enumerators report no changes of their
/// own and simply hand back the current anchor.
final class ItemEnumerator: NSObject, NSFileProviderEnumerator, @unchecked Sendable {
    let container: NSFileProviderItemIdentifier
    let client: AtticClient
    let identifiers: Identifiers
    let serverID: UUID
    private var tasks: [Task<Void, Never>] = []
    private let lock = NSLock()

    init(container: NSFileProviderItemIdentifier, client: AtticClient, identifiers: Identifiers, serverID: UUID) {
        self.container = container
        self.client = client
        self.identifiers = identifiers
        self.serverID = serverID
    }

    func invalidate() {
        self.lock.withLock {
            for task in self.tasks { task.cancel() }
            self.tasks.removeAll()
        }
    }

    private func run(_ work: @escaping @Sendable () async -> Void) {
        let task = Task { await work() }
        self.lock.withLock { self.tasks.append(task) }
    }

    func enumerateItems(for observer: any NSFileProviderEnumerationObserver, startingAt page: NSFileProviderPage) {
        nonisolated(unsafe) let observer = observer
        let pageData = page.rawValue
        let isInitial = pageData == NSFileProviderPage.initialPageSortedByName as Data || pageData == NSFileProviderPage.initialPageSortedByDate as Data
        self.run {
            do {
                switch self.container {
                case .workingSet, .trashContainer:
                    // The working set fills in through changes; the trash is the server's own.
                    observer.finishEnumerating(upTo: nil)
                default:
                    guard let id = self.identifiers.id(for: self.container) else {
                        throw NSFileProviderError(.noSuchItem)
                    }
                    let cursor = isInitial ? nil : PageCursor.cursor(from: pageData)
                    let result = try await self.client.children(of: id, cursor: cursor)
                    observer.didEnumerate(result.items.map { FileProviderItem($0, identifiers: self.identifiers) })
                    observer.finishEnumerating(upTo: result.nextCursor.map { NSFileProviderPage(PageCursor.data($0)) })
                }
            } catch {
                observer.finishEnumeratingWithError(ProviderError.map(error))
            }
        }
    }

    func enumerateChanges(for observer: any NSFileProviderChangeObserver, from anchor: NSFileProviderSyncAnchor) {
        nonisolated(unsafe) let observer = observer
        let anchorData = anchor.rawValue
        self.run {
            guard let start = SyncAnchor(data: anchorData), start.serverID == self.serverID else {
                observer.finishEnumeratingWithError(NSFileProviderError(.syncAnchorExpired))
                return
            }
            guard self.container == .workingSet else {
                observer.finishEnumeratingChanges(upTo: anchor, moreComing: false)
                return
            }
            // Items whose download policy changed here, reported again so the system sees it.
            let pending = DownloadPolicy.takePending()
            do {
                var local: [ItemDTO] = []
                for id in pending {
                    if let item = try? await self.client.item(id) { local.append(item) }
                }
                let changes = try await self.client.changes(since: start.seq)
                let updated = local.filter { item in !changes.items.contains { $0.id == item.id } } + changes.items
                if !updated.isEmpty {
                    observer.didUpdate(updated.map { FileProviderItem($0, identifiers: self.identifiers) })
                }
                if !changes.deletedIDs.isEmpty {
                    observer.didDeleteItems(withIdentifiers: changes.deletedIDs.map(self.identifiers.identifier(for:)))
                }
                let next = SyncAnchor(seq: changes.anchor, serverID: self.serverID)
                observer.finishEnumeratingChanges(upTo: NSFileProviderSyncAnchor(next.data), moreComing: changes.hasMore)
            } catch {
                for id in pending { DownloadPolicy.markPending(id) }
                observer.finishEnumeratingWithError(ProviderError.map(error))
            }
        }
    }

    func currentSyncAnchor(completionHandler: @escaping (NSFileProviderSyncAnchor?) -> Void) {
        nonisolated(unsafe) let completionHandler = completionHandler
        self.run {
            let seq = try? await self.client.currentAnchor()
            completionHandler(seq.map { NSFileProviderSyncAnchor(SyncAnchor(seq: $0, serverID: self.serverID).data) })
        }
    }
}
