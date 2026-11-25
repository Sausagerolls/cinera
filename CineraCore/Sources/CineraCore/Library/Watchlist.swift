import Foundation
import Observation

/// "Watch later" list, stored on the server as a playlist named
/// "Watchlist" so it follows the user to every device and Jellyfin app.
@MainActor
@Observable
public final class Watchlist {
    public static let shared = Watchlist()
    public static let playlistName = "Watchlist"

    public private(set) var items: [BaseItem] = []
    public private(set) var loaded = false
    @ObservationIgnored private var playlistId: String?

    private init() {}

    public func contains(_ id: String) -> Bool { items.contains { $0.id == id } }

    public func load() async {
        guard let client = Session.shared.client else { return }
        if playlistId == nil { playlistId = try? await client.findPlaylist(named: Self.playlistName)?.id }
        if let pid = playlistId { items = (try? await client.playlistItems(pid)) ?? items }
        loaded = true
    }

    /// Adds or removes. Returns the new state.
    @discardableResult
    public func toggle(_ item: BaseItem) async -> Bool {
        guard let client = Session.shared.client else { return contains(item.id) }
        if let existing = items.first(where: { $0.id == item.id }) {
            items.removeAll { $0.id == item.id }
            if let pid = playlistId, let entry = existing.playlistItemId {
                try? await client.removeFromPlaylist(pid, entryIds: [entry])
            }
            return false
        }
        items.insert(item, at: 0)
        do {
            if let pid = playlistId {
                try await client.addToPlaylist(pid, itemIds: [item.id])
            } else if let found = try await client.findPlaylist(named: Self.playlistName) {
                playlistId = found.id
                try await client.addToPlaylist(found.id, itemIds: [item.id])
            } else {
                playlistId = try await client.createPlaylist(named: Self.playlistName, ids: [item.id])
            }
            await load()   // picks up the entry id needed to remove it later
        } catch {
            items.removeAll { $0.id == item.id }
        }
        return contains(item.id)
    }

    public func reset() {
        items = []
        playlistId = nil
        loaded = false
    }
}
