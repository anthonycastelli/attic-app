import Foundation

/// Finder's Keep Downloaded and Remove Download, item by item, on top of the "New files and
/// folders" setting. Written by the right-click actions and the app, read by the File
/// Provider, through the app group.
///
/// The system only learns an item's download policy when the File Provider reports the item
/// again, so every change also queues the item; the next working-set update reports it.
public enum DownloadPolicy {
    public enum Choice: String, Codable, Sendable {
        /// Downloaded ahead and never freed by the system.
        case keep
        /// Downloaded when opened and freed when space runs low, even inside a kept folder.
        case onDemand
    }

    static let key = "downloadPolicies"
    static let pendingKey = "downloadPoliciesPending"
    static let evictionsKey = "downloadEvictionsPending"

    public static func choice(for id: UUID, defaults: UserDefaults = AppGroup.defaults) -> Choice? {
        (defaults.dictionary(forKey: self.key)?[id.uuidString] as? String).flatMap(Choice.init(rawValue:))
    }

    /// Every item set to Keep Downloaded, for the list in Settings.
    public static func kept(defaults: UserDefaults = AppGroup.defaults) -> [UUID] {
        (defaults.dictionary(forKey: self.key) ?? [:])
            .filter { $0.value as? String == Choice.keep.rawValue }
            .keys
            .compactMap(UUID.init(uuidString:))
    }

    /// Sets an item's choice, or clears it with `nil` so the item follows its folder again.
    public static func set(_ choice: Choice?, for id: UUID, defaults: UserDefaults = AppGroup.defaults) {
        var choices = defaults.dictionary(forKey: self.key) ?? [:]
        choices[id.uuidString] = choice?.rawValue
        defaults.set(choices, forKey: self.key)
        self.markPending(id, defaults: defaults)
        if choice == .keep { self.finishEviction(id, defaults: defaults) }
    }

    /// Queues an item to be reported to the system again, as when a setting it inherits changed.
    public static func markPending(_ id: UUID, defaults: UserDefaults = AppGroup.defaults) {
        var pending = Set(defaults.stringArray(forKey: self.pendingKey) ?? [])
        pending.insert(id.uuidString)
        defaults.set(Array(pending), forKey: self.pendingKey)
    }

    /// The queued items, emptying the queue.
    public static func takePending(defaults: UserDefaults = AppGroup.defaults) -> [UUID] {
        let pending = defaults.stringArray(forKey: self.pendingKey) ?? []
        defaults.removeObject(forKey: self.pendingKey)
        return pending.compactMap(UUID.init(uuidString:))
    }

    // MARK: Evictions waiting for a file to close

    /// Remove Download on a file an app has open (Finder's preview of a video holds it while
    /// it's selected): the Mac app frees it once it's closed.
    public static func queueEviction(_ id: UUID, defaults: UserDefaults = AppGroup.defaults) {
        var queued = Set(defaults.stringArray(forKey: self.evictionsKey) ?? [])
        queued.insert(id.uuidString)
        defaults.set(Array(queued), forKey: self.evictionsKey)
    }

    public static func queuedEvictions(defaults: UserDefaults = AppGroup.defaults) -> [UUID] {
        (defaults.stringArray(forKey: self.evictionsKey) ?? []).compactMap(UUID.init(uuidString:))
    }

    /// Takes an item off the eviction queue: it was freed, or it's kept again.
    public static func finishEviction(_ id: UUID, defaults: UserDefaults = AppGroup.defaults) {
        let queued = (defaults.stringArray(forKey: self.evictionsKey) ?? []).filter { $0 != id.uuidString }
        defaults.set(queued, forKey: self.evictionsKey)
    }

    /// EBUSY, alone or under the File Provider's own error: an app has the file open.
    public static func isFileOpen(_ error: any Error) -> Bool {
        var next: NSError? = error as NSError
        while let error = next {
            if error.domain == NSPOSIXErrorDomain, error.code == Int(EBUSY) { return true }
            next = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    /// Forgets every choice, as when signing out.
    public static func reset(defaults: UserDefaults = AppGroup.defaults) {
        defaults.removeObject(forKey: self.key)
        defaults.removeObject(forKey: self.pendingKey)
        defaults.removeObject(forKey: self.evictionsKey)
    }
}
