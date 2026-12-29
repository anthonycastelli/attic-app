import AtticAPI
import AtticKit
import FileProvider

/// Attic in Finder and the Files app.
///
/// Files stay on the server until they're opened. Reading is here; creating, editing,
/// moving and deleting are in `FileProviderExtension+Writing.swift`.
final class FileProviderExtension: NSObject, NSFileProviderReplicatedExtension, @unchecked Sendable {
    let domain: NSFileProviderDomain
    let client: AtticClient?
    let identifiers: Identifiers
    let serverID: UUID
    private let liveUpdates: LiveUpdates?

    required init(domain: NSFileProviderDomain) {
        self.domain = domain
        self.client = AtticClient.restore()
        let account = AccountStore().load()
        self.identifiers = Identifiers(rootID: account?.rootItemID ?? UUID())
        self.serverID = account?.serverID ?? UUID()
        self.liveUpdates = self.client.map { LiveUpdates(client: $0, domain: domain) }
        super.init()
    }

    func invalidate() {
        self.liveUpdates?.stop()
    }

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
                // Shown in the app's Activity while it downloads; named once the details arrive.
                let (destination, dto) = try await TransferMonitor.shared.track(.download, name: nil, totalBytes: 0, progress: progress) { transfer in
                    // The details and the content at once: one round trip instead of two, for
                    // each of the many files git or a build opens.
                    async let content = client.download(id, progress: progress)
                    var dto = try await client.item(id)
                    TransferMonitor.shared.update(transfer, name: dto.name, totalBytes: dto.size)
                    var (downloaded, version) = try await content
                    if let got = version, got != dto.contentVersion {
                        // Changed between the two requests: describe what was downloaded.
                        dto = try await client.item(id)
                    }
                    // And if the details have moved on past it, download again. Old content
                    // labelled as the new version would let the next save undo that change.
                    var attempts = 0
                    while let got = version, got != dto.contentVersion {
                        attempts += 1
                        guard attempts <= 3 else { throw NSFileProviderError(.serverUnreachable) }
                        try? FileManager.default.removeItem(at: downloaded)
                        (downloaded, version) = try await client.download(id, progress: progress)
                        dto = try await client.item(id)
                    }
                    // Move out of URLSession's folder before it's cleaned up.
                    let destination = try self.temporaryURL()
                    try FileManager.default.moveItem(at: downloaded, to: destination)
                    return (destination, dto)
                }
                ActivityLog.record(.downloaded, name: dto.name)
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

    func enumerator(for container: NSFileProviderItemIdentifier, request _: NSFileProviderRequest) throws -> any NSFileProviderEnumerator {
        ItemEnumerator(container: container, client: try self.requireClient(), identifiers: self.identifiers, serverID: self.serverID)
    }
}
