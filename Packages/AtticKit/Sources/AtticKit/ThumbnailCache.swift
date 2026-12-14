import AtticAPI
import Foundation

/// Thumbnails from the server, kept in memory and in Caches by item, version and size, so
/// scrolling a folder of photos asks the server once per picture. Files without a picture
/// are remembered too, for the life of the process.
public actor ThumbnailCache {
    public static let shared = ThumbnailCache()

    private let memory = NSCache<NSString, NSData>()
    private var missing: Set<String> = []
    /// The picture, and whether the server answered (a failed connection isn't remembered).
    private var inFlight: [String: Task<(Data?, answered: Bool), Never>] = [:]
    private let folder: URL

    public init(folder: URL = URL.cachesDirectory.appending(path: "Thumbnails", directoryHint: .isDirectory)) {
        self.folder = folder
        self.memory.countLimit = 400
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Whether a file of this name could have a picture, so rows don't ask for the rest.
    public nonisolated static func mayHaveThumbnail(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return [
            "jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "tiff", "tif", "bmp", "avif",
            "mov", "mp4", "m4v", "avi", "mkv", "webm", "mp3", "m4a", "aac", "flac", "pdf",
        ].contains(ext)
    }

    public func thumbnail(for item: ItemDTO, size: ThumbnailSize = .small, client: AtticClient) async -> Data? {
        guard item.kind == .file, Self.mayHaveThumbnail(item.name) else { return nil }
        let key = "\(item.id.uuidString)-\(item.contentVersion)-\(size.rawValue)"
        if let data = self.memory.object(forKey: key as NSString) { return data as Data }
        if self.missing.contains(key) { return nil }
        if let task = self.inFlight[key] { return await task.value.0 }
        let file = self.folder.appending(path: key + ".jpg")
        let task = Task<(Data?, answered: Bool), Never> {
            if let data = try? Data(contentsOf: file) { return (data, true) }
            do {
                let data = try await client.thumbnail(of: item.id, version: item.contentVersion, size: size)
                if let data { try? data.write(to: file, options: .atomic) }
                return (data, true)
            } catch {
                return (nil, false)
            }
        }
        self.inFlight[key] = task
        let (data, answered) = await task.value
        self.inFlight[key] = nil
        if let data {
            self.memory.setObject(data as NSData, forKey: key as NSString)
        } else if answered {
            self.missing.insert(key)
        }
        return data
    }
}
