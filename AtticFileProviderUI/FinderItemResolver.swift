import AtticKit
import FileProvider
import Foundation
import os

/// Turns the identifiers Finder hands a right-click action into Attic item IDs.
///
/// On the Mac, Finder doesn't pass the identifiers the File Provider extension made (each
/// item's UUID). It passes its own, like `__fp/fs/docID(6595461)`, and only
/// `getUserVisibleURL` understands those (Apple DTS, developer forums thread 798024). So
/// an identifier that isn't one of ours becomes a path in Finder, and the path becomes
/// the item: first through the File Provider, then by walking the folders by name.
struct FinderItemResolver {
    static let log = Logger(subsystem: "com.anthony.Attic.FileProviderUI", category: "actions")

    let identifiers: ItemIdentifiers
    let client: AtticClient
    let domainIdentifier: NSFileProviderDomainIdentifier

    func resolve(_ itemIdentifiers: [NSFileProviderItemIdentifier]) async -> [UUID] {
        var ids: [UUID] = []
        for identifier in itemIdentifiers {
            if let id = await self.resolve(identifier) {
                ids.append(id)
            } else {
                Self.log.error("No Attic item for \(identifier.rawValue, privacy: .public)")
            }
        }
        return ids
    }

    private func resolve(_ identifier: NSFileProviderItemIdentifier) async -> UUID? {
        if let id = self.identifiers.id(for: identifier) { return id }

        let domain = NSFileProviderDomain(identifier: self.domainIdentifier, displayName: "Attic")
        guard let manager = NSFileProviderManager(for: domain) else { return nil }
        let url: URL
        do {
            url = try await manager.getUserVisibleURL(for: identifier)
        } catch {
            Self.log.error("No Finder path for \(identifier.rawValue, privacy: .public): \(error, privacy: .public)")
            return nil
        }

        // The File Provider knows which of its items sits at that path.
        if let (ours, _) = try? await NSFileProviderManager.identifierForUserVisibleFile(at: url),
           let id = self.identifiers.id(for: ours)
        {
            return id
        }

        // Otherwise walk down from the top folder, one name at a time.
        guard let root = try? await manager.getUserVisibleURL(for: .rootContainer) else { return nil }
        let rootPath = root.standardizedFileURL.pathComponents
        let path = url.standardizedFileURL.pathComponents
        guard path.count >= rootPath.count, Array(path.prefix(rootPath.count)) == rootPath else {
            Self.log.error("\(identifier.rawValue, privacy: .public) is outside Attic")
            return nil
        }
        var current = self.identifiers.rootID
        for name in path.dropFirst(rootPath.count) {
            guard let next = await self.child(named: name, in: current) else {
                Self.log.error("No item named \(name, privacy: .private) on the server")
                return nil
            }
            current = next
        }
        return current
    }

    private func child(named name: String, in parent: UUID) async -> UUID? {
        var cursor: String?
        repeat {
            guard let page = try? await self.client.children(of: parent, cursor: cursor) else { return nil }
            // Finder and the server can differ in Unicode normalization (é as one or two
            // characters), so names are compared as Swift strings, which ignores that.
            if let item = page.items.first(where: { $0.name == name }) { return item.id }
            cursor = page.nextCursor
        } while cursor != nil
        return nil
    }
}

private extension NSFileProviderManager {
    static func identifierForUserVisibleFile(at url: URL) async throws
        -> (NSFileProviderItemIdentifier, NSFileProviderDomainIdentifier)
    {
        try await withCheckedThrowingContinuation { continuation in
            NSFileProviderManager.getIdentifierForUserVisibleFile(at: url) { identifier, domain, error in
                if let identifier, let domain {
                    continuation.resume(returning: (identifier, domain))
                } else {
                    continuation.resume(throwing: error ?? CocoaError(.fileNoSuchFile))
                }
            }
        }
    }
}
