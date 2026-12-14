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

    public static func choice(for id: UUID, defaults: UserDefaults = AppGroup.defaults) -> Choice? {
        (defaults.dictionary(forKey: self.key)?[id.uuidString] as? String).flatMap(Choice.init(rawValue:))
    }

    /// Sets an item's choice, or clears it with `nil` so the item follows its folder again.
    public static func set(_ choice: Choice?, for id: UUID, defaults: UserDefaults = AppGroup.defaults) {
        var choices = defaults.dictionary(forKey: self.key) ?? [:]
        choices[id.uuidString] = choice?.rawValue
        defaults.set(choices, forKey: self.key)
        self.markPending(id, defaults: defaults)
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

    /// Forgets every choice, as when signing out.
    public static func reset(defaults: UserDefaults = AppGroup.defaults) {
        defaults.removeObject(forKey: self.key)
        defaults.removeObject(forKey: self.pendingKey)
    }
}
