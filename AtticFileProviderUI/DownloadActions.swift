import AtticKit
import FileProvider
import Foundation

#if os(macOS)
    /// Keep Downloaded and Remove Download. Both leave the item in Attic: they only decide
    /// whether this Mac keeps a copy.
    struct DownloadActions {
        let identifiers: ItemIdentifiers
        /// Thread-safe, but not marked Sendable.
        nonisolated(unsafe) let manager: NSFileProviderManager

        init?(identifiers: ItemIdentifiers, domainIdentifier: NSFileProviderDomainIdentifier) {
            let domain = NSFileProviderDomain(identifier: domainIdentifier, displayName: "Attic")
            guard let manager = NSFileProviderManager(for: domain) else { return nil }
            self.identifiers = identifiers
            self.manager = manager
        }

        /// Downloads the items, and everything in a folder, and keeps them downloaded.
        func keep(_ ids: [UUID]) async throws {
            for id in ids { DownloadPolicy.set(.keep, for: id) }
            try await self.manager.signalEnumerator(for: .workingSet)
            for id in ids {
                // A folder downloads through its policy; a file can start right away.
                try? await self.manager.requestDownloadForItem(withIdentifier: self.identifiers.identifier(for: id))
            }
        }

        /// Frees the space the items take on this Mac. They stay in Attic and download
        /// again when opened.
        func remove(_ ids: [UUID]) async throws {
            let keepsEverything = AppGroup.defaults.bool(forKey: "keepDownloaded")
            for id in ids {
                // Inside a kept folder the item needs a choice of its own, or it stays kept.
                DownloadPolicy.set(keepsEverything ? .onDemand : nil, for: id)
            }
            try await self.manager.signalEnumerator(for: .workingSet)
            for id in ids { try await self.evict(id) }
        }

        /// The system only frees an item once it has seen the new policy, which takes a
        /// moment, so a refusal is tried again for a few seconds. A file an app has open
        /// (Finder's preview of a selected video) can't be freed until it's closed: it's left
        /// to the Mac app, which frees it then.
        private func evict(_ id: UUID) async throws {
            let identifier = self.identifiers.identifier(for: id)
            var attempt = 0
            while true {
                attempt += 1
                do {
                    try await self.manager.evictItem(identifier: identifier)
                    return
                } catch where Self.isStillKept(error) && attempt < 12 {
                    if attempt == 4, DownloadPolicy.choice(for: id) == nil {
                        // Still kept: a folder above it is set to Keep Downloaded.
                        DownloadPolicy.set(.onDemand, for: id)
                        try? await self.manager.signalEnumerator(for: .workingSet)
                    }
                    try await Task.sleep(for: .milliseconds(500))
                } catch where DownloadPolicy.isFileOpen(error) {
                    guard attempt < 4 else {
                        DownloadPolicy.queueEviction(id)
                        return
                    }
                    try await Task.sleep(for: .milliseconds(500))
                }
            }
        }

        private static func isStillKept(_ error: any Error) -> Bool {
            guard let error = error as? NSFileProviderError else { return false }
            return [.nonEvictable, .nonEvictableChildren].contains(error.code)
        }
    }
#endif
