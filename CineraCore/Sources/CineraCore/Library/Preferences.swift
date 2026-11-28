import Foundation
import Observation

/// Hidden libraries (Pro). Hiding only applies while Pro is active, so a
/// lapsed refund never strands content out of sight.
@MainActor
@Observable
public final class LibraryVisibility {
    public static let shared = LibraryVisibility()

    public private(set) var hiddenIds: Set<String> {
        didSet { UserDefaults.standard.set(Array(hiddenIds), forKey: "cinera.hiddenLibraries") }
    }

    private init() {
        hiddenIds = Set(UserDefaults.standard.stringArray(forKey: "cinera.hiddenLibraries") ?? [])
    }

    public func reload() {
        let v = Set(UserDefaults.standard.stringArray(forKey: "cinera.hiddenLibraries") ?? [])
        if v != hiddenIds { hiddenIds = v; LibraryStore.shared.invalidateHome() }
    }

    public func isVisible(_ id: String) -> Bool {
        !(ProStore.shared.isPro && hiddenIds.contains(id))
    }

    public var hasHidden: Bool { ProStore.shared.isPro && !hiddenIds.isEmpty }

    public func setVisible(_ id: String, _ visible: Bool) {
        if visible { hiddenIds.remove(id) } else { hiddenIds.insert(id) }
        LibraryStore.shared.invalidateHome()
    }
}

// MARK: - Home layout

public enum HomeSectionKind: String, Codable, Sendable, CaseIterable {
    case featured, continueWatching, nextUp, watchlist, latestMovies, latestEpisodes, unwatchedPicks, favourites, collections, playlists, downloads, library, custom

    public var title: String {
        switch self {
        case .featured: return "Featured"
        case .continueWatching: return "Continue Watching"
        case .nextUp: return "Next Up"
        case .watchlist: return "Watchlist"
        case .collections: return "Collections"
        case .playlists: return "Playlists"
        case .latestMovies: return "Recently Added Films"
        case .latestEpisodes: return "New Episodes"
        case .unwatchedPicks: return "Something New to Watch"
        case .favourites: return "Favourites"
        case .downloads: return "On This Device"
        case .library: return "Latest in Library"
        case .custom: return "Custom Row"
        }
    }

    public var icon: String {
        switch self {
        case .featured: return "sparkles.tv"
        case .continueWatching: return "play.circle"
        case .nextUp: return "forward.end"
        case .watchlist: return "bookmark"
        case .collections: return "square.stack"
        case .playlists: return "music.note.list"
        case .latestMovies: return "film"
        case .latestEpisodes: return "tv"
        case .unwatchedPicks: return "dice"
        case .favourites: return "heart"
        case .downloads: return "arrow.down.circle"
        case .library: return "rectangle.stack"
        case .custom: return "wand.and.stars"
        }
    }

    public var detail: String {
        switch self {
        case .featured: return "Large artwork carousel of recent additions"
        case .continueWatching: return "Films and episodes you've started"
        case .nextUp: return "The next episode of shows you're watching"
        case .watchlist: return "Things you've saved to watch later"
        case .collections: return "Film collections and box sets"
        case .playlists: return "Your Jellyfin playlists"
        case .latestMovies: return "Newest films across your libraries"
        case .latestEpisodes: return "Newest episodes across your libraries"
        case .unwatchedPicks: return "Random films you haven't seen"
        case .favourites: return "Titles you've favourited"
        case .downloads: return "Downloaded for offline viewing"
        case .library: return "Newest items in one library"
        case .custom: return "Your own row from filters"
        }
    }
}

/// A user-built home row (Pro): any mix of filters.
public struct CustomRow: Codable, Hashable, Sendable, Identifiable {
    public var id = UUID().uuidString
    public var title: String
    public var showsFilms = true
    public var showsShows = false
    public var libraryId: String?
    public var genre: String?
    public var decade: Int?
    public var resolution: ResolutionFilter = .any
    public var watch: WatchFilter = .all
    public var sort: SortOrder = .random
    /// When set, the row shows this playlist (filters are ignored).
    public var playlistId: String?

    public init(title: String) { self.title = title }

    public var types: [ItemKind] {
        var t: [ItemKind] = []
        if showsFilms { t.append(.movie) }
        if showsShows { t.append(.series) }
        return t.isEmpty ? [.movie] : t
    }

    public var query: JellyfinClient.ItemQuery {
        var q = JellyfinClient.ItemQuery(parentId: libraryId, types: types)
        q.genres = genre.map { [$0] } ?? []
        if let decade { q.years = Array(decade..<(decade + 10)) }
        q.resolution = resolution
        q.filter = watch
        q.sort = sort
        q.ascending = sort.defaultAscending
        q.limit = 30
        return q
    }
}

public struct HomeSection: Codable, Hashable, Identifiable, Sendable {
    public var kind: HomeSectionKind
    public var libraryId: String?
    public var enabled: Bool
    public var custom: CustomRow?
    /// The library's name when last seen, for rows whose library isn't on
    /// the server in use (rows sync between accounts and devices).
    public var libraryName: String?

    public init(kind: HomeSectionKind, libraryId: String? = nil, enabled: Bool, custom: CustomRow? = nil) {
        self.kind = kind; self.libraryId = libraryId; self.enabled = enabled; self.custom = custom
    }

    /// Row name for the home editor: the library's real name for "Latest
    /// in" rows.
    @MainActor public var editorTitle: String {
        if let custom { return custom.title }
        guard kind == .library, let id = libraryId else { return kind.title }
        let name = LibraryStore.shared.libraries.first { $0.id == id }?.displayName ?? libraryName
        return "Latest in " + (name ?? "an Unknown Library")
    }

    /// Second line in the home editor.
    @MainActor public var editorDetail: String {
        guard kind == .library, let id = libraryId else { return kind.detail }
        if LibraryStore.shared.libraries.isEmpty { return kind.detail }
        if !LibraryStore.shared.libraries.contains(where: { $0.id == id }) {
            return "Library on another server or account. Not shown here."
        }
        let type = LibraryStore.shared.libraries.first { $0.id == id }?.libraryKind
        switch type {
        case .movies: return "Newest films in this library"
        case .tvshows: return "Newest episodes and shows in this library"
        default: return "Newest items in this library"
        }
    }

    public var id: String {
        if let custom { return "custom.\(custom.id)" }
        return libraryId.map { "library.\($0)" } ?? kind.rawValue
    }
}

/// The rearrangeable home screen: order and visibility of each row.
@MainActor
@Observable
public final class HomeLayout {
    public static let shared = HomeLayout()

    public var sections: [HomeSection] { didSet { persist() } }

    public static let defaults: [HomeSection] = [
        .init(kind: .featured, enabled: true),
        .init(kind: .continueWatching, enabled: true),
        .init(kind: .nextUp, enabled: true),
        .init(kind: .watchlist, enabled: true),
        .init(kind: .latestMovies, enabled: true),
        .init(kind: .latestEpisodes, enabled: true),
        .init(kind: .unwatchedPicks, enabled: true),
        .init(kind: .favourites, enabled: true),
        .init(kind: .collections, enabled: false),
        .init(kind: .playlists, enabled: false),
        .init(kind: .downloads, enabled: true),
    ]

    private init() {
        if let data = UserDefaults.standard.data(forKey: "cinera.homeLayout"),
           let s = try? JSONDecoder().decode([HomeSection].self, from: data) {
            sections = s
        } else {
            sections = Self.defaults
        }
    }

    public func reload() {
        if let data = UserDefaults.standard.data(forKey: "cinera.homeLayout"),
           let s = try? JSONDecoder().decode([HomeSection].self, from: data), s != sections {
            sections = s
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(sections) {
            UserDefaults.standard.set(data, forKey: "cinera.homeLayout")
        }
    }

    /// Adds a (disabled) "Latest in …" row for any library not yet listed,
    /// and any row kind added in an app update.
    public func syncLibraries(_ libs: [BaseItem]) {
        for d in Self.defaults where !sections.contains(where: { $0.kind == d.kind && $0.custom == nil }) {
            sections.append(HomeSection(kind: d.kind, libraryId: nil, enabled: false))
        }
        let known = Set(sections.compactMap(\.libraryId))
        let new = libs.filter { !known.contains($0.id) }
        if !new.isEmpty {
            sections += new.map {
                var s = HomeSection(kind: .library, libraryId: $0.id, enabled: false)
                s.libraryName = $0.displayName
                return s
            }
        }
        // Remember names, so rows read properly when on another server.
        for i in sections.indices {
            if let id = sections[i].libraryId, let lib = libs.first(where: { $0.id == id }), sections[i].libraryName != lib.displayName {
                sections[i].libraryName = lib.displayName
            }
        }
    }

    public func move(from: IndexSet, to: Int) { sections.move(fromOffsets: from, toOffset: to) }

    public func toggle(_ id: String) {
        guard let i = sections.firstIndex(where: { $0.id == id }) else { return }
        sections[i].enabled.toggle()
    }

    public func reset() { sections = Self.defaults }

    public func addCustom(_ row: CustomRow) {
        sections.insert(HomeSection(kind: .custom, enabled: true, custom: row), at: min(3, sections.count))
    }

    public func updateCustom(_ row: CustomRow) {
        guard let i = sections.firstIndex(where: { $0.custom?.id == row.id }) else { return }
        sections[i].custom = row
    }

    public func remove(_ id: String) { sections.removeAll { $0.id == id } }
}
