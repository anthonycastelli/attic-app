import AtticAPI
import AtticKit
import FileProvider

/// Changes made in Finder or the Files app, sent to the server.
///
/// Every write carries the version this device last saw. When the server has moved on,
/// a content edit is kept as a "conflicted copy" next to the original, so nobody's work is
/// lost, and a rename or move is applied on top of the newer version.
extension FileProviderExtension {
    func createItem(
        basedOn template: NSFileProviderItem,
        fields _: NSFileProviderItemFields,
        contents url: URL?,
        options: NSFileProviderCreateItemOptions = [],
        request _: NSFileProviderRequest,
        completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, (any Error)?) -> Void,
    ) -> Progress {
        nonisolated(unsafe) let completionHandler = completionHandler
        nonisolated(unsafe) let template = template
        let progress = Progress(totalUnitCount: max(template.documentSize??.int64Value ?? 1, 1))
        return self.perform(progress) {
            do {
                let client = try self.requireClient()
                let name = template.filename
                if ItemName.isIgnored(name) {
                    throw NSFileProviderError(.excludedFromSync)
                }
                guard let parent = self.identifiers.id(for: template.parentItemIdentifier) else {
                    throw NSFileProviderError(.noSuchItem)
                }
                let created: ItemDTO
                // Packages (.rtfd, .xcodeproj, .app) arrive as folders too, with no content.
                let isFolder = (template.contentType ?? nil)?.conforms(to: .directory) == true
                if isFolder {
                    created = try await self.createFolder(named: name, in: parent, client: client, mayExist: options.contains(.mayAlreadyExist))
                } else if template.contentType == .symbolicLink {
                    // Links point at paths on one Mac; they'd be broken anywhere else.
                    throw NSFileProviderError(.excludedFromSync)
                } else {
                    guard let url else {
                        // The system is importing what's on disk again, and this file was never
                        // downloaded: it's the server's item of that name, or nothing.
                        guard options.contains(.mayAlreadyExist) else { throw NSFileProviderError(.cannotSynchronize) }
                        let existing = try await client.child(named: name, in: parent)
                        completionHandler(existing.map { FileProviderItem($0, identifiers: self.identifiers) }, [], false, nil)
                        return
                    }
                    created = try await self.uploadNew(url, named: name, in: parent, client: client, progress: progress)
                }
                ActivityLog.record(isFolder ? .created : .uploaded, name: created.name)
                completionHandler(FileProviderItem(created, identifiers: self.identifiers), [], false, nil)
            } catch {
                completionHandler(nil, [], false, ProviderError.map(error))
            }
        }
    }

    private func createFolder(named name: String, in parent: UUID, client: AtticClient, mayExist: Bool) async throws -> ItemDTO {
        do {
            return try await client.createFolder(named: name, in: parent)
        } catch let error as AtticClientError where error.code == .nameTaken {
            // The same folder made on two devices is one folder.
            if let existing = try await client.child(named: name, in: parent), existing.kind == .folder {
                return existing
            }
            guard !mayExist else { throw error }
            return try await client.createFolder(named: ItemName.conflictedCopy(of: name, device: DeviceName.current), in: parent)
        }
    }

    private func uploadNew(_ url: URL, named name: String, in parent: UUID, client: AtticClient, progress: Progress) async throws -> ItemDTO {
        try await TransferMonitor.shared.track(.upload, name: name, totalBytes: Self.size(of: url), progress: progress) { _ in
            try await self.uploadNewUntracked(url, named: name, in: parent, client: client, progress: progress)
        }
    }

    /// The size of a file about to upload, for the app's Activity.
    static func size(of url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    private func uploadNewUntracked(_ url: URL, named name: String, in parent: UUID, client: AtticClient, progress: Progress) async throws -> ItemDTO {
        do {
            return try await client.upload(url, parentID: parent, name: name, progress: progress)
        } catch let error as AtticClientError where error.code == .nameTaken {
            // Another device saved a file with this name first: keep both.
            let copy = ItemName.conflictedCopy(of: name, device: DeviceName.current)
            return try await client.upload(url, parentID: parent, name: copy, progress: progress)
        }
    }

    func modifyItem(
        _ item: NSFileProviderItem,
        baseVersion: NSFileProviderItemVersion,
        changedFields: NSFileProviderItemFields,
        contents url: URL?,
        options _: NSFileProviderModifyItemOptions = [],
        request _: NSFileProviderRequest,
        completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, (any Error)?) -> Void,
    ) -> Progress {
        nonisolated(unsafe) let completionHandler = completionHandler
        nonisolated(unsafe) let item = item
        let baseContent = ItemVersion.value(baseVersion.contentVersion)
        let baseMetadata = ItemVersion.value(baseVersion.metadataVersion)
        let progress = Progress(totalUnitCount: max(item.documentSize??.int64Value ?? 1, 1))
        return self.perform(progress) {
            do {
                let client = try self.requireClient()
                guard let id = self.identifiers.id(for: item.itemIdentifier) else { throw NSFileProviderError(.noSuchItem) }
                var current: ItemDTO?
                var isConflict = false

                if changedFields.contains(.contents), let url {
                    let edit = try await TransferMonitor.shared.track(.upload, name: item.filename, totalBytes: Self.size(of: url), progress: progress) { _ in
                        try await self.uploadEdit(
                            url,
                            of: id,
                            name: item.filename,
                            base: baseContent,
                            client: client,
                            progress: progress,
                        )
                    }
                    current = edit.item
                    isConflict = edit.isConflict
                }

                if !changedFields.isDisjoint(with: [.filename, .parentItemIdentifier]), id != self.identifiers.rootID {
                    var request = UpdateItemRequest(baseMetadataVersion: baseMetadata)
                    if changedFields.contains(.filename) { request.name = item.filename }
                    if changedFields.contains(.parentItemIdentifier) {
                        guard let parent = self.identifiers.id(for: item.parentItemIdentifier) else {
                            throw NSFileProviderError(.noSuchItem)
                        }
                        request.parentID = parent
                    }
                    let moved = try await self.applyMetadata(request, to: id, client: client)
                    ActivityLog.record(changedFields.contains(.parentItemIdentifier) ? .moved : .renamed, name: moved.name)
                    current = moved
                }

                let result: ItemDTO
                if let current { result = current } else { result = try await client.item(id) }
                // Dates, tags and the like stay local; everything asked for is handled.
                // After a conflict the file on disk is still this device's edit, now safe in
                // the copy: fetch the server's content, or the next save would replace it.
                completionHandler(FileProviderItem(result, identifiers: self.identifiers), [], isConflict, nil)
            } catch {
                completionHandler(nil, [], false, ProviderError.map(error))
            }
        }
    }

    /// Uploads an edit. If the file changed on the server since this device's version,
    /// the edit becomes a conflicted copy beside it and the server's version stays.
    private func uploadEdit(_ url: URL, of id: UUID, name: String, base: Int64?, client: AtticClient, progress: Progress)
        async throws -> (item: ItemDTO, isConflict: Bool)
    {
        do {
            let item = try await client.upload(url, replacing: id, baseContentVersion: base, progress: progress)
            ActivityLog.record(.uploaded, name: item.name)
            return (item, false)
        } catch let AtticClientError.api(.versionConflict, _, serverItem, _) {
            let server: ItemDTO
            if let serverItem { server = serverItem } else { server = try await client.item(id) }
            let copy = ItemName.conflictedCopy(of: name, device: DeviceName.current)
            if let parent = server.parentID {
                _ = try await client.upload(url, parentID: parent, name: copy, progress: progress)
                ActivityLog.record(.conflict, name: copy)
            }
            return (server, true)
        }
    }

    /// Renames or moves. On a version conflict the change is applied to the newer version:
    /// the last rename wins, as it would on one Mac.
    private func applyMetadata(_ request: UpdateItemRequest, to id: UUID, client: AtticClient) async throws -> ItemDTO {
        do {
            return try await client.update(id, request)
        } catch let AtticClientError.api(.versionConflict, _, serverItem, _) {
            var retry = request
            if let serverItem {
                retry.baseMetadataVersion = serverItem.metadataVersion
            } else {
                retry.baseMetadataVersion = try await client.item(id).metadataVersion
            }
            return try await client.update(id, retry)
        } catch let error as AtticClientError where error.code == .nameTaken {
            // Something else already has the name in the destination.
            var retry = request
            let item = try await client.item(id)
            retry.name = ItemName.conflictedCopy(of: request.name ?? item.name, device: DeviceName.current)
            return try await client.update(id, retry)
        }
    }

    func deleteItem(
        identifier: NSFileProviderItemIdentifier,
        baseVersion: NSFileProviderItemVersion,
        options _: NSFileProviderDeleteItemOptions = [],
        request _: NSFileProviderRequest,
        completionHandler: @escaping ((any Error)?) -> Void,
    ) -> Progress {
        nonisolated(unsafe) let completionHandler = completionHandler
        let baseContent = ItemVersion.value(baseVersion.contentVersion)
        return self.perform {
            do {
                let client = try self.requireClient()
                guard let id = self.identifiers.id(for: identifier), id != self.identifiers.rootID else {
                    throw NSFileProviderError(.deletionRejected)
                }
                // The name, for Recent Activity: the delete only carries the identifier.
                let name = try? await client.item(id).name
                // Deleting goes to the server's trash, where it can be restored for 30 days.
                try await client.delete(id, baseContentVersion: baseContent)
                if let name { ActivityLog.record(.deleted, name: name) }
                completionHandler(nil)
            } catch let error as AtticClientError where error.code == .notFound {
                completionHandler(nil) // already gone
            } catch let error as AtticClientError where error.code == .versionConflict {
                // Changed elsewhere since this device saw it: bring the new version back.
                completionHandler(NSFileProviderError(.deletionRejected))
            } catch {
                completionHandler(ProviderError.map(error))
            }
        }
    }
}
