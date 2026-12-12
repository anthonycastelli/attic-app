import AtticAPI
import AtticKit
import FileProvider

/// Attic in Finder and the Files app.
///
/// Files stay on the server until they're opened. This first version reads only: it
/// lists folders, downloads content on demand and follows the change feed. Writing back
/// comes with two-way sync.
final class FileProviderExtension: NSObject, NSFileProviderReplicatedExtension, @unchecked Sendable {
    let domain: NSFileProviderDomain
    let client: AtticClient?
    let identifiers: Identifiers
    let serverID: UUID

    required init(domain: NSFileProviderDomain) {
        self.domain = domain
        self.client = AtticClient.restore()
        let account = AccountStore().load()
        self.identifiers = Identifiers(rootID: account?.rootItemID ?? UUID())
        self.serverID = account?.serverID ?? UUID()
        super.init()
    }

    func invalidate() {}

    /// The signed-in client, or the error that sends Finder's "Sign in" banner.
    func requireClient() throws -> AtticClient {
        guard let client else { throw NSFileProviderError(.notAuthenticated) }
        return client
    }

    /// Runs async work for a File Provider call and returns its progress.
    func perform(_ progress: Progress = Progress(totalUnitCount: 1), _ work: @escaping @Sendable () async -> Void) -> Progress {
        let task = Task { await work() }
        progress.cancellationHandler = { task.cancel() }
        return progress
    }

    func item(
        for identifier: NSFileProviderItemIdentifier,
        request _: NSFileProviderRequest,
        completionHandler: @escaping (NSFileProviderItem?, (any Error)?) -> Void,
    ) -> Progress {
        nonisolated(unsafe) let completionHandler = completionHandler
        return self.perform {
            do {
                let client = try self.requireClient()
                guard let id = self.identifiers.id(for: identifier) else { throw NSFileProviderError(.noSuchItem) }
                let dto = try await client.item(id)
                completionHandler(FileProviderItem(dto, identifiers: self.identifiers), nil)
            } catch {
                completionHandler(nil, ProviderError.map(error))
            }
        }
    }

    func fetchContents(
        for identifier: NSFileProviderItemIdentifier,
        version _: NSFileProviderItemVersion?,
        request _: NSFileProviderRequest,
        completionHandler: @escaping (URL?, NSFileProviderItem?, (any Error)?) -> Void,
    ) -> Progress {
        nonisolated(unsafe) let completionHandler = completionHandler
        let progress = Progress(totalUnitCount: 100)
        return self.perform(progress) {
            do {
                let client = try self.requireClient()
                guard let id = self.identifiers.id(for: identifier) else { throw NSFileProviderError(.noSuchItem) }
                var dto = try await client.item(id)
                progress.totalUnitCount = max(dto.size, 1)
                let (downloaded, version) = try await client.download(id, progress: progress)
                // Move out of URLSession's folder before it's cleaned up.
                let destination = try self.temporaryURL()
                try FileManager.default.moveItem(at: downloaded, to: destination)
                if let version, version != dto.contentVersion {
                    // Changed between the two requests: describe what was downloaded.
                    dto = try await client.item(id)
                }
                completionHandler(destination, FileProviderItem(dto, identifiers: self.identifiers), nil)
            } catch {
                completionHandler(nil, nil, ProviderError.map(error))
            }
        }
    }

    func temporaryURL() throws -> URL {
        let folder = try NSFileProviderManager(for: self.domain)?.temporaryDirectoryURL()
            ?? FileManager.default.temporaryDirectory
        return folder.appending(path: UUID().uuidString)
    }

    func createItem(
        basedOn _: NSFileProviderItem,
        fields _: NSFileProviderItemFields,
        contents _: URL?,
        options _: NSFileProviderCreateItemOptions = [],
        request _: NSFileProviderRequest,
        completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, (any Error)?) -> Void,
    ) -> Progress {
        completionHandler(nil, [], false, CocoaError(.featureUnsupported))
        return Progress()
    }

    func modifyItem(
        _: NSFileProviderItem,
        baseVersion _: NSFileProviderItemVersion,
        changedFields _: NSFileProviderItemFields,
        contents _: URL?,
        options _: NSFileProviderModifyItemOptions = [],
        request _: NSFileProviderRequest,
        completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, (any Error)?) -> Void,
    ) -> Progress {
        completionHandler(nil, [], false, CocoaError(.featureUnsupported))
        return Progress()
    }

    func deleteItem(
        identifier _: NSFileProviderItemIdentifier,
        baseVersion _: NSFileProviderItemVersion,
        options _: NSFileProviderDeleteItemOptions = [],
        request _: NSFileProviderRequest,
        completionHandler: @escaping ((any Error)?) -> Void,
    ) -> Progress {
        completionHandler(CocoaError(.featureUnsupported))
        return Progress()
    }

    func enumerator(for container: NSFileProviderItemIdentifier, request _: NSFileProviderRequest) throws -> any NSFileProviderEnumerator {
        ItemEnumerator(container: container, client: try self.requireClient(), identifiers: self.identifiers, serverID: self.serverID)
    }
}
