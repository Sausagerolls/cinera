import Foundation
import Observation

/// The user's video playlists, for "Add to Playlist" menus and editing.
@MainActor
@Observable
public final class PlaylistStore {
    public static let shared = PlaylistStore()

    public private(set) var playlists: [BaseItem] = []
    @ObservationIgnored private var loadedAt: Date?
    /// Set by "New Playlist…" in a menu; the root view shows the sheet.
    public var pendingNew: [BaseItem]?
    /// Bumped after any change, so open playlist pages reload.
    public private(set) var revision = 0
    public var lastError: String?

    private init() {}

    public func load(force: Bool = false) async {
        guard let client = Session.shared.client, !Connectivity.shared.isOffline else { return }
        if !force, let loadedAt, Date().timeIntervalSince(loadedAt) < 60 { return }
        playlists = (try? await client.playlists()) ?? playlists
        loadedAt = Date()
    }

    @discardableResult
    public func create(named name: String, with items: [BaseItem]) async -> String? {
        guard let client = Session.shared.client else { return nil }
        do {
            let id = try await client.createPlaylist(named: name, ids: items.map(\.id))
            await changed()
            return id
        } catch { lastError = "Couldn't create the playlist: \(error.localizedDescription)"; return nil }
    }

    public func add(_ items: [BaseItem], to playlist: BaseItem) async {
        guard let client = Session.shared.client else { return }
        do { try await client.addToPlaylist(playlist.id, itemIds: items.map(\.id)); await changed() }
        catch { lastError = "Couldn't add to \(playlist.displayName): \(error.localizedDescription)" }
    }

    /// `entries` are the items as they came from the playlist (with their entry ids).
    public func remove(_ entries: [BaseItem], from playlist: BaseItem) async {
        guard let client = Session.shared.client else { return }
        let ids = entries.compactMap(\.playlistItemId)
        guard !ids.isEmpty else { return }
        do { try await client.removeFromPlaylist(playlist.id, entryIds: ids); await changed() }
        catch { lastError = "Couldn't remove: \(error.localizedDescription)" }
    }

    public func move(_ entry: BaseItem, in playlist: BaseItem, to index: Int) async {
        guard let client = Session.shared.client, let eid = entry.playlistItemId else { return }
        do { try await client.movePlaylistItem(playlist.id, entryId: eid, to: index); revision += 1 }
        catch { lastError = "Couldn't reorder: \(error.localizedDescription)" }
    }

    public func rename(_ playlist: BaseItem, to name: String) async {
        guard let client = Session.shared.client else { return }
        do { try await client.renamePlaylist(playlist.id, name: name); await changed() }
        catch { lastError = "Couldn't rename: \(error.localizedDescription)" }
    }

    public func delete(_ playlist: BaseItem) async {
        guard let client = Session.shared.client else { return }
        do { try await client.deleteItem(playlist.id); await changed() }
        catch { lastError = "Couldn't delete the playlist: \(error.localizedDescription)" }
    }

    private func changed() async {
        revision += 1
        await load(force: true)
        LibraryStore.shared.invalidateHome()
    }
}
