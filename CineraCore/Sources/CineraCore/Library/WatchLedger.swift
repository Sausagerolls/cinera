import Foundation

/// One title's latest watch state on this device, with when it changed.
public struct WatchEntry: Codable, Sendable, Equatable {
    public var position: Double
    public var played: Bool
    public var updatedAt: Date
}

/// What's been watched on this device and when, for sharing with the
/// user's other devices over the local network (the Mac's shared library)
/// while there's no server. The most recent change wins everywhere, and
/// anything learnt from another device is queued for the server too.
@MainActor
public final class WatchLedger {
    public static let shared = WatchLedger()

    public private(set) var entries: [String: WatchEntry]
    private let url = DownloadManager.appDirectory.appendingPathComponent("watch-ledger.json")
    /// How far back to share.
    private let window: TimeInterval = 90 * 24 * 3600

    private init() {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        entries = (try? Data(contentsOf: url)).flatMap { try? d.decode([String: WatchEntry].self, from: $0) } ?? [:]
    }

    /// Something was watched, stopped or marked here.
    public func note(_ id: String, position: TimeInterval, played: Bool, at date: Date = Date()) {
        guard !id.isEmpty, !id.hasPrefix("cinera-") else { return }
        entries[id] = WatchEntry(position: played ? 0 : max(position, 0), played: played, updatedAt: date)
        persist()
    }

    /// Recent entries, to send to another device.
    public func recent() -> [String: WatchEntry] {
        let cutoff = Date().addingTimeInterval(-window)
        return entries.filter { $0.value.updatedAt > cutoff }
    }

    /// Takes whatever is newer from another device. Returns how many changed.
    @discardableResult
    public func merge(_ remote: [String: WatchEntry], from source: String) async -> Int {
        var changed = 0
        for (id, r) in remote {
            if let mine = entries[id], mine.updatedAt >= r.updatedAt.addingTimeInterval(-0.5) { continue }
            entries[id] = r
            DownloadManager.shared.applyWatch(id, position: r.position, played: r.played, at: r.updatedAt)
            // The server hears about it when Cinera next reaches it.
            await OfflineProgressQueue.shared.record(itemId: id, position: r.position, played: r.played, date: r.updatedAt)
            changed += 1
        }
        if changed > 0 {
            persist()
            LibraryStore.shared.noteUserDataChanged()
            DebugLog.write("[WatchSync] took \(changed) newer from \(source)")
        }
        return changed
    }

    private func persist() {
        // Keep the file small: drop entries older than the sharing window.
        let cutoff = Date().addingTimeInterval(-window * 2)
        entries = entries.filter { $0.value.updatedAt > cutoff }
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        try? e.encode(entries).write(to: url, options: .atomic)
    }
}

/// What two devices exchange: whose watch history it is, and the entries.
struct WatchSyncPayload: Codable {
    var userId: String
    var serverId: String?
    var entries: [String: WatchEntry]
}
