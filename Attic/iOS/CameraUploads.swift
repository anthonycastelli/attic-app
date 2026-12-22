import AtticAPI
import AtticKit
import BackgroundTasks
import Network
import Photos
import SwiftUI

/// Backs up the photo library to `Camera Uploads/<year>` in the person's Attic, named by
/// when each photo was taken ("2026-12-14 09.30.12.heic"), the way Dropbox does. It runs
/// while the app is open, when the library changes, and in background processing time
/// iOS grants. Each photo is uploaded once: the ones done are remembered by their library
/// ID, per account.
@MainActor
@Observable
final class CameraUploads: NSObject {
    static let shared = CameraUploads()
    nonisolated static let taskIdentifier = "com.anthony.Attic.camera-uploads"
    nonisolated static let folderName = "Camera Uploads"

    enum Status: Equatable {
        case off
        case needsAccess
        case idle
        case scanning
        case uploading(name: String, remaining: Int)
        case waitingForWiFi
        case failed(String)
    }

    var status: Status = .off
    /// Photos and videos not yet uploaded, as of the last look.
    var remaining = 0
    var uploadedCount = 0
    var lastBackup: Date?
    var fraction: Double = 0

    @ObservationIgnored @AppStorage("cameraUploads.enabled") var isEnabled = false
    @ObservationIgnored @AppStorage("cameraUploads.videos") var includesVideos = true
    @ObservationIgnored @AppStorage("cameraUploads.cellular") var usesCellular = false

    /// The account Camera Uploads was turned on for. Someone else signing in on this device
    /// has to turn it on themselves before photos go to theirs.
    @ObservationIgnored @AppStorage("cameraUploads.userID") private var ownerID = ""

    private var running: Task<Void, Never>?
    /// The app's client, for passes the photo library starts.
    private var client: AtticClient?
    private var observing = false
    private let path = NWPathMonitor()
    private var isExpensive = false

    override init() {
        super.init()
        self.path.pathUpdateHandler = { path in
            Task { @MainActor in
                let uploads = CameraUploads.shared
                uploads.isExpensive = path.isExpensive || path.isConstrained
                if !uploads.isExpensive, uploads.status == .waitingForWiFi { uploads.backUp(client: nil) }
            }
        }
        self.path.start(queue: .global(qos: .utility))
        self.lastBackup = UserDefaults.standard.object(forKey: "cameraUploads.lastBackup") as? Date
        self.status = self.isEnabled ? .idle : .off
    }

    var isRunning: Bool { self.running != nil }

    // MARK: Turning on and off

    /// Asks for photo access and starts the first backup.
    func enable(client: AtticClient?) async {
        let access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard access == .authorized || access == .limited else {
            self.isEnabled = false
            self.status = .needsAccess
            return
        }
        self.ownerID = client?.store.load()?.user.id.uuidString ?? ""
        self.isEnabled = true
        self.status = .idle
        self.startObserving()
        self.backUp(client: client)
    }

    func disable() {
        self.isEnabled = false
        self.running?.cancel()
        self.running = nil
        self.status = .off
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
    }

    /// Stops for a sign-out. The setting stays, for the same person signing in again.
    func signedOut() {
        self.running?.cancel()
        self.client = nil
        self.status = self.isEnabled ? .idle : .off
    }

    func signedIn(as userID: UUID) {
        if self.isEnabled, !self.ownerID.isEmpty, self.ownerID != userID.uuidString { self.disable() }
    }

    private func startObserving() {
        guard !self.observing else { return }
        self.observing = true
        PHPhotoLibrary.shared().register(self)
    }

    // MARK: Background time

    /// Called once at launch, before the app finishes launching.
    nonisolated static func registerBackgroundTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: self.taskIdentifier, using: .main) { task in
            // The task object is only touched on the main queue, where iOS hands it over.
            nonisolated(unsafe) let task = task
            Task { @MainActor in
                let uploads = CameraUploads.shared
                guard uploads.isEnabled, let client = AtticClient.restore() else {
                    task.setTaskCompleted(success: true)
                    return
                }
                task.expirationHandler = {
                    Task { @MainActor in uploads.running?.cancel() }
                }
                uploads.backUp(client: client)
                await uploads.running?.value
                uploads.scheduleBackground()
                task.setTaskCompleted(success: uploads.remaining == 0)
            }
        }
    }

    /// Asks iOS for time to carry on later, on any network (cellular is checked on run).
    func scheduleBackground() {
        guard self.isEnabled else { return }
        let request = BGProcessingTaskRequest(identifier: Self.taskIdentifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    // MARK: Backing up

    /// Starts a backup pass unless one is running.
    func backUp(client: AtticClient?) {
        guard let client = client ?? self.client else { return }
        self.client = client
        guard self.isEnabled, self.running == nil else { return }
        self.startObserving()
        self.running = Task { [weak self] in
            await self?.run(client: client)
            self?.running = nil
        }
    }

    private func run(client: AtticClient) async {
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard access == .authorized || access == .limited else {
            self.status = .needsAccess
            return
        }
        guard let account = client.store.load(), let root = account.rootItemID else { return }
        let userID = account.user.id
        guard self.ownerID.isEmpty || self.ownerID == userID.uuidString else {
            self.disable()
            return
        }
        self.ownerID = userID.uuidString
        self.status = .scanning
        var done = UploadedAssets.load(serverID: account.serverID, userID: userID)
        let pending = self.pendingAssets(excluding: done.ids)
        self.remaining = pending.count
        self.uploadedCount = done.ids.count
        guard !pending.isEmpty else {
            self.finish()
            return
        }

        var folders = FolderCache(root: root)
        for (index, asset) in pending.enumerated() {
            if Task.isCancelled { break }
            if self.isExpensive, !self.usesCellular {
                self.status = .waitingForWiFi
                return
            }
            guard let resource = Self.primaryResource(of: asset) else {
                done.insert(asset.localIdentifier)
                continue
            }
            let name = Self.fileName(for: asset, resource: resource)
            self.status = .uploading(name: name, remaining: pending.count - index)
            self.fraction = 0
            do {
                let year = String(Calendar.current.component(.year, from: asset.creationDate ?? .now))
                let folder = try await folders.folder(year, client: client)
                let file = try await Self.export(resource)
                defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
                try await self.upload(file, named: name, to: folder, client: client)
                done.insert(asset.localIdentifier)
                done.save()
                self.uploadedCount = done.ids.count
                self.remaining = pending.count - index - 1
            } catch is CancellationError {
                break
            } catch {
                if AtticClientError.needsSignIn(error) || (error as? AtticClientError) == .offline {
                    self.status = .failed(error.localizedDescription)
                    return
                }
                if let code = (error as? AtticClientError)?.code, code == .quotaExceeded || code == .volumeFull {
                    self.status = .failed(error.localizedDescription)
                    return
                }
                // One photo that can't be read (an iCloud original that won't download)
                // shouldn't stop the rest; it's tried again next time.
                continue
            }
        }
        done.save()
        if Task.isCancelled {
            self.status = .idle
        } else {
            self.finish()
        }
    }

    private func finish() {
        self.status = .idle
        self.lastBackup = .now
        UserDefaults.standard.set(self.lastBackup, forKey: "cameraUploads.lastBackup")
    }

    /// Uploads under the photo's name; when the name is taken by the same photo it counts
    /// as done, and by another (two in the same second) the new one gets " 2", " 3"...
    private func upload(_ file: URL, named name: String, to folder: UUID, client: AtticClient) async throws {
        let size = try Int64(file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        for attempt in 1...20 {
            let candidate = attempt == 1 ? name : "\(base) \(attempt).\(ext)"
            let progress = Progress()
            let watcher = Task { @MainActor in
                while !Task.isCancelled {
                    self.fraction = progress.fractionCompleted
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
            defer { watcher.cancel() }
            do {
                _ = try await client.upload(file, parentID: folder, name: candidate, progress: progress)
                return
            } catch let error as AtticClientError where error.code == .nameTaken {
                if case let .api(_, _, item, _) = error, item?.size == size { return }
            }
        }
        throw AtticClientError.invalidResponse(status: 409)
    }

    /// Photos (and videos, when on) not uploaded yet, oldest first.
    private func pendingAssets(excluding done: Set<String>) -> [PHAsset] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeiTunesSynced, .typeCloudShared]
        options.predicate = self.includesVideos
            ? NSPredicate(format: "mediaType == %d || mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
            : NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        let result = PHAsset.fetchAssets(with: options)
        var pending: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in
            if !done.contains(asset.localIdentifier) { pending.append(asset) }
        }
        return pending
    }

    /// The photo or video as it looks now: the edited one when it was edited.
    nonisolated static func primaryResource(of asset: PHAsset) -> PHAssetResource? {
        let resources = PHAssetResource.assetResources(for: asset)
        let preferred: [PHAssetResourceType] = asset.mediaType == .video
            ? [.fullSizeVideo, .video]
            : [.fullSizePhoto, .photo]
        for type in preferred {
            if let match = resources.first(where: { $0.type == type }) { return match }
        }
        return resources.first
    }

    nonisolated static func fileName(for asset: PHAsset, resource: PHAssetResource) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let stamp = formatter.string(from: asset.creationDate ?? asset.modificationDate ?? .now)
        let ext = (resource.originalFilename as NSString).pathExtension.lowercased()
        return stamp + "." + (ext.isEmpty ? (asset.mediaType == .video ? "mov" : "jpg") : ext)
    }

    /// Writes the resource to a temporary file, downloading it from iCloud if needed.
    nonisolated static func export(_ resource: PHAssetResource) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "camera-upload-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: resource.originalFilename.isEmpty ? "photo" : resource.originalFilename)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: file, options: options)
        return file
    }
}

extension CameraUploads: PHPhotoLibraryChangeObserver {
    /// New photos while the app is open go up right away.
    nonisolated func photoLibraryDidChange(_: PHChange) {
        Task { @MainActor in
            guard UIApplication.shared.applicationState == .active else { return }
            CameraUploads.shared.backUp(client: nil)
        }
    }
}

/// The library IDs of photos already uploaded to one account.
struct UploadedAssets {
    var serverID: UUID
    var userID: UUID
    var ids: Set<String>
    private var unsaved = 0

    static func file(serverID: UUID, userID: UUID) -> URL {
        URL.applicationSupportDirectory.appending(path: "camera-uploads-\(serverID.uuidString)-\(userID.uuidString).json")
    }

    static func load(serverID: UUID, userID: UUID) -> UploadedAssets {
        let file = self.file(serverID: serverID, userID: userID)
        // 0.2.5 and earlier kept one list per server: it's whoever's signed in now.
        let old = URL.applicationSupportDirectory.appending(path: "camera-uploads-\(serverID.uuidString).json")
        if !FileManager.default.fileExists(atPath: file.path) { try? FileManager.default.moveItem(at: old, to: file) }
        let ids = (try? Data(contentsOf: file))
            .flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        return UploadedAssets(serverID: serverID, userID: userID, ids: Set(ids))
    }

    mutating func insert(_ id: String) {
        self.ids.insert(id)
        self.unsaved += 1
    }

    /// Saves every 20 photos, and at the end.
    mutating func save() {
        guard self.unsaved > 0 else { return }
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(Array(self.ids)) {
            try? data.write(to: Self.file(serverID: self.serverID, userID: self.userID), options: .atomic)
        }
        self.unsaved = 0
    }
}

/// Finds or makes `Camera Uploads` and its year folders, once per pass.
struct FolderCache {
    let root: UUID
    private var uploads: UUID?
    private var years: [String: UUID] = [:]

    init(root: UUID) {
        self.root = root
    }

    mutating func folder(_ year: String, client: AtticClient) async throws -> UUID {
        if let id = self.years[year] { return id }
        let uploads = try await self.uploadsFolder(client: client)
        let id = try await Self.child(named: year, in: uploads, client: client)
        self.years[year] = id
        return id
    }

    private mutating func uploadsFolder(client: AtticClient) async throws -> UUID {
        if let uploads { return uploads }
        let id = try await Self.child(named: CameraUploads.folderName, in: self.root, client: client)
        self.uploads = id
        return id
    }

    private static func child(named name: String, in parent: UUID, client: AtticClient) async throws -> UUID {
        do {
            return try await client.createFolder(named: name, in: parent).id
        } catch let error as AtticClientError where error.code == .nameTaken {
            if case let .api(_, _, item, _) = error, let item, item.kind == .folder { return item.id }
            throw error
        }
    }
}

/// Camera Uploads in the Account tab.
struct CameraUploadsSection: View {
    @Environment(AppModel.self) private var model
    @State private var uploads = CameraUploads.shared
    @State private var isOn = CameraUploads.shared.isEnabled

    var body: some View {
        Section {
            Toggle("Camera Uploads", isOn: Binding(get: { self.isOn }, set: { value in
                self.isOn = value
                if value {
                    Task {
                        await self.uploads.enable(client: self.model.client)
                        self.isOn = self.uploads.isEnabled
                    }
                } else {
                    self.uploads.disable()
                }
            }))
            if self.isOn {
                self.statusRow
                Toggle("Include Videos", isOn: Binding(get: { self.uploads.includesVideos }, set: { self.uploads.includesVideos = $0 }))
                Toggle("Use Cellular Data", isOn: Binding(get: { self.uploads.usesCellular }, set: { value in
                    self.uploads.usesCellular = value
                    if value { self.uploads.backUp(client: self.model.client) }
                }))
            }
        } header: {
            Text("Photos")
        } footer: {
            if self.uploads.status == .needsAccess {
                Text("Attic needs access to your photos. Turn it on in Settings › Apps › Attic › Photos.")
            } else {
                Text("Backs up your photos and videos to \(CameraUploads.folderName) in your Attic, by year, while Attic is open and in the background.")
            }
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        switch self.uploads.status {
        case let .uploading(name, remaining):
            VStack(alignment: .leading, spacing: 6) {
                Text("Uploading \(remaining) items")
                ProgressView(value: self.uploads.fraction)
                Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        case .scanning:
            LabeledContent("Looking for new photos") { ProgressView() }
        case .waitingForWiFi:
            LabeledContent("Waiting for Wi-Fi", value: String(localized: "\(self.uploads.remaining) to upload"))
        case let .failed(reason):
            VStack(alignment: .leading, spacing: 4) {
                Text("Backup paused")
                Text(reason).font(.caption).foregroundStyle(.secondary)
                Button("Try Again") { self.uploads.backUp(client: self.model.client) }
            }
        case .needsAccess:
            Text("No access to Photos").foregroundStyle(.secondary)
        case .idle, .off:
            if let last = self.uploads.lastBackup {
                LabeledContent("Up to date", value: last.formatted(.relative(presentation: .named)))
            } else {
                LabeledContent("Starting…") { ProgressView() }
            }
        }
    }
}

#if DEBUG
    #Preview {
        Form { CameraUploadsSection() }
            .environment(PreviewData.model)
    }
#endif
