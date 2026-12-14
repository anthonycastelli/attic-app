import AtticAPI
import AtticKit
import FileProvider

/// Finder and the Files app show the server's pictures of photos, videos, PDFs and song
/// covers without downloading the files.
extension FileProviderExtension: NSFileProviderThumbnailing {
    func fetchThumbnails(
        for itemIdentifiers: [NSFileProviderItemIdentifier],
        requestedSize size: CGSize,
        perThumbnailCompletionHandler: @escaping (NSFileProviderItemIdentifier, Data?, (any Error)?) -> Void,
        completionHandler: @escaping ((any Error)?) -> Void,
    ) -> Progress {
        nonisolated(unsafe) let perThumbnail = perThumbnailCompletionHandler
        nonisolated(unsafe) let completionHandler = completionHandler
        let progress = Progress(totalUnitCount: Int64(itemIdentifiers.count))
        let thumbnailSize: ThumbnailSize = max(size.width, size.height) > CGFloat(ThumbnailSize.small.pixels) ? .large : .small
        return self.perform(progress) {
            guard let client = self.client else {
                completionHandler(NSFileProviderError(.notAuthenticated))
                return
            }
            // The server draws a few at a time; Finder asks for a screenful.
            await withTaskGroup(of: Void.self) { group in
                var running = 0
                for identifier in itemIdentifiers {
                    if running == 4 {
                        await group.next()
                        running -= 1
                    }
                    running += 1
                    group.addTask {
                        defer { progress.completedUnitCount += 1 }
                        guard !Task.isCancelled, let id = self.identifiers.id(for: identifier) else {
                            perThumbnail(identifier, nil, nil)
                            return
                        }
                        do {
                            // Version 0 isn't a real one, so the server doesn't mark the
                            // picture as never changing; the system keeps its own copy by
                            // item version.
                            let data = try await client.thumbnail(of: id, version: 0, size: thumbnailSize)
                            perThumbnail(identifier, data, nil)
                        } catch {
                            perThumbnail(identifier, nil, ProviderError.map(error))
                        }
                    }
                }
            }
            completionHandler(Task.isCancelled ? CocoaError(.userCancelled) : nil)
        }
    }
}
