import Foundation
import Observation

public enum LibraryKind: String, Sendable {
    case movies, tvshows, other

    public init(collectionType: String?) {
        switch collectionType?.lowercased() {
        case "movies": self = .movies
        case "tvshows": self = .tvshows
        default: self = .other
        }
    }

    public var itemTypes: [ItemKind] {
        switch self {
        case .movies: return [.movie]
        case .tvshows: return [.series]
        case .other: return [.movie, .series, .video]
        }
    }

    public var icon: String {
        switch self {
        case .movies: return "film"
        case .tvshows: return "tv"
        case .other: return "folder"
        }
    }
}

public extension BaseItem {
    var libraryKind: LibraryKind { LibraryKind(collectionType: collectionType) }
}

/// Server libraries plus everything the home screen shows.
@MainActor
@Observable
public final class LibraryStore {
    public static let shared = LibraryStore()

    public private(set) var libraries: [BaseItem] = []
    public private(set) var isLoading = false
    public private(set) var lastError: String?

    // Home rows
    public private(set) var featured: [BaseItem] = []
    public private(set) var continueWatching: [BaseItem] = []
    public private(set) var nextUp: [BaseItem] = []
    public private(set) var latestMovies: [BaseItem] = []
    public private(set) var latestEpisodes: [BaseItem] = []
    public private(set) var favourites: [BaseItem] = []
    public private(set) var unwatchedPicks: [BaseItem] = []
    public private(set) var latestByLibrary: [String: [BaseItem]] = [:]
    public private(set) var collections: [BaseItem] = []
    /// Collections and playlists that hold films (`.movie`) or TV
    /// (`.series`), worked out per kind. nil until checked.
    public private(set) var collectionsByKind: [ItemKind: [BaseItem]] = [:]
    public private(set) var playlistsByKind: [ItemKind: [BaseItem]] = [:]
    @ObservationIgnored private var groupingsAt: Date?
    @ObservationIgnored private var groupingsTask: Task<Void, Never>?

    public func collections(containing kind: ItemKind) -> [BaseItem]? { collectionsByKind[kind] }
    public func playlists(containing kind: ItemKind) -> [BaseItem]? { playlistsByKind[kind] }

    /// Sorts every collection and playlist into films and TV (a mixed one
    /// counts for both). Reused for 10 minutes.
    public func loadGroupings(force: Bool = false) async {
        if !force, let at = groupingsAt, Date().timeIntervalSince(at) < 600 { return }
        if let running = groupingsTask { await running.value; return }
        guard let client = Session.shared.client, !Connectivity.shared.isOffline else { return }
        let task = Task { await performLoadGroupings(client: client) }
        groupingsTask = task
        await task.value
        groupingsTask = nil
    }

    private func performLoadGroupings(client: JellyfinClient) async {
        var q = JellyfinClient.ItemQuery(types: [.boxSet])
        q.sort = .title
        guard let all = try? await client.items(q).items else { return }
        let lists = (try? await client.playlists()) ?? []
        // Collection id -> kinds inside.
        var colKinds: [String: Set<ItemKind>] = [:]
        await withTaskGroup(of: (String, Set<ItemKind>).self) { group in
            for c in all {
                group.addTask {
                    var found: Set<ItemKind> = []
                    for kind in [ItemKind.movie, .series] {
                        var cq = JellyfinClient.ItemQuery(parentId: c.id, types: [kind])
                        cq.limit = 1
                        cq.light = true
                        if ((try? await client.items(cq).items.count) ?? 0) > 0 { found.insert(kind) }
                    }
                    return (c.id, found)
                }
            }
            for await (id, kinds) in group { colKinds[id] = kinds }
        }
        var listKinds: [String: Set<ItemKind>] = [:]
        await withTaskGroup(of: (String, Set<ItemKind>).self) { group in
            for p in lists {
                group.addTask {
                    let items = (try? await client.playlistItems(p.id)) ?? []
                    var found: Set<ItemKind> = []
                    if items.contains(where: { $0.type == .movie }) { found.insert(.movie) }
                    if items.contains(where: { $0.type == .episode || $0.type == .series || $0.type == .season }) { found.insert(.series) }
                    return (p.id, found)
                }
            }
            for await (id, kinds) in group { listKinds[id] = kinds }
        }
        for kind in [ItemKind.movie, .series] {
            collectionsByKind[kind] = all.filter { colKinds[$0.id]?.contains(kind) == true }
            playlistsByKind[kind] = lists.filter { listKinds[$0.id]?.contains(kind) == true }
        }
        groupingsAt = Date()
        DebugLog.write("[Library] groupings: films \(collectionsByKind[.movie]?.count ?? 0) collections, \(playlistsByKind[.movie]?.count ?? 0) playlists; TV \(collectionsByKind[.series]?.count ?? 0) collections, \(playlistsByKind[.series]?.count ?? 0) playlists")
    }
    public private(set) var customRows: [String: [BaseItem]] = [:]
    public private(set) var playlists: [BaseItem] = []
    public private(set) var homeLoadedAt: Date?

    /// Bumped when an item's watched/favourite state changes so open views refresh.
    public private(set) var userDataRevision = 0

    /// Playback stopped or progress changed: open pages re-read watch state.
    public func noteUserDataChanged() { userDataRevision += 1 }

    private init() {}

    // MARK: Libraries

    /// Video libraries the user can see (music, books etc. are skipped).
    public var visibleLibraries: [BaseItem] {
        let vis = LibraryVisibility.shared
        return libraries.filter { vis.isVisible($0.id) }
    }
    public var movieLibraries: [BaseItem] { visibleLibraries.filter { $0.libraryKind == .movies } }
    public var showLibraries: [BaseItem] { visibleLibraries.filter { $0.libraryKind == .tvshows } }
    public var otherLibraries: [BaseItem] { visibleLibraries.filter { $0.libraryKind == .other } }

    public func loadLibraries() async {
        guard let client = Session.shared.client else { return }
        do {
            let views = try await client.userViews()
            libraries = views.filter {
                let t = $0.collectionType?.lowercased()
                return t == "movies" || t == "tvshows" || t == "homevideos" || t == "mixed" || t == nil
            }
            lastError = nil
        } catch {
            // A view rebuilding cancels its task; that's not a server error.
            if Self.isCancellation(error) { return }
            lastError = error.localizedDescription
            DebugLog.write("[Library] views failed: \(error.localizedDescription)")
        }
    }

    static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    // MARK: Home

    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    /// Coming back to the app: refresh if the rows are a while old (things
    /// may have been watched on another device).
    /// When the server last said items were added, changed or removed.
    public private(set) var libraryChangedAt = Date.distantPast
    public func noteLibraryChanged() { libraryChangedAt = Date() }

    public func refreshIfStale(olderThan seconds: TimeInterval = 120) {
        guard let t = homeLoadedAt, Date().timeIntervalSince(t) > seconds, !Connectivity.shared.isOffline else { return }
        Task { await loadHome(force: true) }
    }

    /// Something changed (playback stopped, watched/favourite toggled):
    /// refresh the home rows shortly, so Continue Watching and Next Up reflect
    /// it without a manual refresh. The short wait lets the server record the
    /// change first, and batches several changes into one reload.
    public func invalidateHome() {
        let wasLoaded = homeLoadedAt != nil
        homeLoadedAt = nil
        guard wasLoaded, !Connectivity.shared.isOffline else { return }
        refreshTask?.cancel()
        refreshTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            await loadHome(force: true)
        }
    }

    /// Fills the user's custom rows (Pro).
    /// One entry per show in Continue Watching: the earliest episode started
    /// (lowest season, then episode), in the place of the show's most
    /// recent entry. Films are untouched.
    static func earliestPerShow(_ items: [BaseItem]) -> [BaseItem] {
        var earliest: [String: BaseItem] = [:]
        for i in items where i.isEpisode {
            guard let sid = i.seriesId else { continue }
            if let e = earliest[sid] {
                let a = (i.parentIndexNumber ?? 0, i.indexNumber ?? 0), b = (e.parentIndexNumber ?? 0, e.indexNumber ?? 0)
                if a < b { earliest[sid] = i }
            } else { earliest[sid] = i }
        }
        var seen: Set<String> = []
        return items.compactMap { i in
            guard i.isEpisode, let sid = i.seriesId else { return i }
            guard !seen.contains(sid) else { return nil }
            seen.insert(sid)
            return earliest[sid]
        }
    }

    public func loadCustomRows() async {
        guard ProStore.shared.isPro, let client = Session.shared.client else { customRows = [:]; return }
        var out: [String: [BaseItem]] = [:]
        for s in HomeLayout.shared.sections where s.enabled {
            guard let row = s.custom else { continue }
            if let pid = row.playlistId {
                var items = ((try? await client.playlistItems(pid)) ?? []).filter { !$0.isAudio }
                // "Only unwatched": hide finished items (in-progress stay).
                if row.watch == .unwatched { items = items.filter { !$0.isPlayed } }
                out[row.id] = items
            } else {
                out[row.id] = (try? await client.items(row.query).items) ?? []
            }
        }
        customRows = out
    }

    @ObservationIgnored private var homeTask: Task<Void, Never>?

    /// Loads the home rows. Runs detached from the calling view, so a view
    /// rebuilding mid-load can't cancel it, and concurrent calls share one load.
    public func loadHome(force: Bool = false) async {
        if let running = homeTask { await running.value; if !force { return } }
        let task = Task { await performLoadHome(force: force) }
        homeTask = task
        await task.value
        homeTask = nil
        ServerConnection.shared.start()
        DownloadManager.shared.resumeQueue()
        Task { await LiveTVStore.shared.checkAvailability(); await ServerAdmin.shared.checkAdmin(); await PlaybackHandoff.shared.refresh() }
    }

    private func performLoadHome(force: Bool) async {
        guard let client = Session.shared.client else { DebugLog.write("[Home] no client"); return }
        if !force, let t = homeLoadedAt, Date().timeIntervalSince(t) < 60 { return }
        isLoading = true
        defer { isLoading = false }
        if libraries.isEmpty || force { await loadLibraries() }

        let hidden = LibraryVisibility.shared.hasHidden
        let movieLibs = movieLibraries.map(\.id)
        let showLibs = showLibraries.map(\.id)
        let visible = visibleLibraries

        async let resume = perLibrary(hidden ? visible.map(\.id) : [nil]) { id in try await client.resume(parentId: id, limit: 24) }
        async let next = perLibrary(hidden ? showLibs : [nil]) { id in try await client.nextUp(parentId: id, limit: 24) }
        async let movies = perLibrary(movieLibs) { id in try await client.latest(parentId: id, types: [.movie], limit: 24) }
        async let episodes = perLibrary(showLibs) { id in try await client.latest(parentId: id, types: [.episode], limit: 24) }
        async let favs = favouriteItems(client)
        async let picks = unwatched(client, libs: movieLibs)

        let (r, n, m, e, f, p) = await (resume, next, movies, episodes, favs, picks)
        continueWatching = Self.earliestPerShow(r)
        nextUp = n
        latestMovies = m.sorted { ($0.dateCreated ?? .distantPast) > ($1.dateCreated ?? .distantPast) }
        latestEpisodes = e.sorted { ($0.dateCreated ?? .distantPast) > ($1.dateCreated ?? .distantPast) }
        favourites = f
        unwatchedPicks = p

        var byLib: [String: [BaseItem]] = [:]
        for lib in visible {
            byLib[lib.id] = (try? await client.latest(parentId: lib.id, types: lib.libraryKind == .tvshows ? [.series, .episode] : lib.libraryKind.itemTypes, limit: 20)) ?? []
        }
        latestByLibrary = byLib

        var cq = JellyfinClient.ItemQuery(types: [.boxSet])
        cq.sort = .title
        cq.limit = 40
        collections = (try? await client.items(cq).items) ?? []
        await Watchlist.shared.load()
        playlists = (try? await client.playlists()) ?? []
        await loadCustomRows()

        // Hero: recent films and shows that have backdrop art.
        let heroPool = (latestMovies.prefix(6) + latestEpisodes.prefix(6).map { $0 })
            .filter { $0.backdropImageTags?.isEmpty == false || $0.parentBackdropImageTags?.isEmpty == false }
        var seen = Set<String>()
        featured = Array(heroPool.filter { seen.insert($0.seriesId ?? $0.id).inserted }.prefix(8))
        // Interrupted (the view was rebuilt): don't record this empty result
        // as loaded, so the next attempt runs straight away.
        if Task.isCancelled || libraries.isEmpty {
            DebugLog.write("[Home] load interrupted, will retry")
            return
        }
        homeLoadedAt = Date()
        lastError = nil
        DebugLog.write("[Home] libs=\(libraries.count) visible=\(visibleLibraries.count) featured=\(featured.count) resume=\(continueWatching.count) next=\(nextUp.count) movies=\(latestMovies.count) eps=\(latestEpisodes.count) picks=\(unwatchedPicks.count)")
        SpotlightIndex.index(continueWatching + nextUp + latestMovies + unwatchedPicks + favourites)
    }

    /// Runs a query once per library (nil = unscoped) and merges the results.
    private func perLibrary(_ ids: [String?], _ fetch: @escaping (String?) async throws -> [BaseItem]) async -> [BaseItem] {
        var out: [BaseItem] = []
        for id in ids {
            if let items = try? await fetch(id) { out += items }
        }
        return out
    }

    private func favouriteItems(_ client: JellyfinClient) async -> [BaseItem] {
        var q = JellyfinClient.ItemQuery(types: [.movie, .series])
        q.filter = .favourites
        q.sort = .dateAdded
        q.ascending = false
        q.limit = 30
        return (try? await client.items(q).items) ?? []
    }

    private func unwatched(_ client: JellyfinClient, libs: [String]) async -> [BaseItem] {
        var out: [BaseItem] = []
        for id in libs {
            var q = JellyfinClient.ItemQuery(parentId: id, types: [.movie])
            q.filter = .unwatched
            q.sort = .random
            q.limit = 16
            out += (try? await client.items(q).items) ?? []
        }
        return Array(out.shuffled().prefix(20))
    }

    // MARK: User data

    public func toggleFavourite(_ item: BaseItem) async -> Bool? {
        guard let client = Session.shared.client else { return nil }
        let value = !item.isFavorite
        do {
            try await client.setFavourite(item.id, value)
            userDataRevision += 1
            invalidateHome()
            return value
        } catch { return nil }
    }

    public func setPlayed(_ item: BaseItem, _ played: Bool) async -> Bool {
        guard let client = Session.shared.client else { return false }
        do {
            try await client.setPlayed(item.id, played)
            await OfflineProgressQueue.shared.forget(item.id)
            DownloadManager.shared.setWatched(item.id, played)
            if item.isPlayable { WatchLedger.shared.note(item.id, position: 0, played: played) }
            WatchStats.shared.markStale()
            applyPlayedLocally(item.id, played)
            userDataRevision += 1
            invalidateHome()
            return true
        } catch { return false }
    }

    /// Shows a watched/unwatched change on Home straight away (the server's
    /// lists follow a moment later): ticks it, and takes a watched title out
    /// of Continue Watching and Next Up.
    private func applyPlayedLocally(_ id: String, _ played: Bool) {
        func update(_ list: [BaseItem]) -> [BaseItem] {
            list.map { i in
                guard i.id == id else { return i }
                var c = i
                var ud = c.userData ?? UserItemData()
                ud.played = played
                if played { ud.playbackPositionTicks = 0; ud.playedPercentage = nil }
                c.userData = ud
                return c
            }
        }
        continueWatching = played ? continueWatching.filter { $0.id != id } : update(continueWatching)
        nextUp = played ? nextUp.filter { $0.id != id } : update(nextUp)
        featured = update(featured)
        latestMovies = update(latestMovies)
        latestEpisodes = update(latestEpisodes)
        favourites = update(favourites)
        unwatchedPicks = played ? unwatchedPicks.filter { $0.id != id } : update(unwatchedPicks)
        latestByLibrary = latestByLibrary.mapValues(update)
        customRows = customRows.mapValues(update)
    }

    public func reset() {
        libraries = []
        featured = []; continueWatching = []; nextUp = []
        latestMovies = []; latestEpisodes = []; favourites = []; unwatchedPicks = []
        latestByLibrary = [:]
        collections = []
        collectionsByKind = [:]
        playlistsByKind = [:]
        groupingsAt = nil
        playlists = []
        homeLoadedAt = nil
        Watchlist.shared.reset()
    }
}

// MARK: - Library browsing

/// Paged grid of one library (or all films / all shows) with sort and filters.
@MainActor
@Observable
public final class LibraryBrowser {
    public let libraryIds: [String]
    public let types: [ItemKind]

    public private(set) var items: [BaseItem] = []
    public private(set) var total = 0
    public private(set) var isLoading = false
    public private(set) var genres: [String] = []
    public var error: String?

    public var sort: SortOrder { didSet { if oldValue != sort { ascending = sort.defaultAscending; persist(); reload() } } }
    public var ascending: Bool { didSet { if oldValue != ascending { persist(); reload() } } }
    public var filter: WatchFilter = .all { didSet { if oldValue != filter { reload() } } }
    public var genre: String? { didSet { if oldValue != genre { reload() } } }
    public var decade: Int? { didSet { if oldValue != decade { reload() } } }
    public var resolution: ResolutionFilter = .any { didSet { if oldValue != resolution { reload() } } }
    public var rating: String? { didSet { if oldValue != rating { reload() } } }
    @ObservationIgnored private var jumpTask: Task<Void, Never>?
    @ObservationIgnored private var lettersTask: Task<Void, Never>?
    public private(set) var ratings: [String] = []
    /// Letters (and "#") that at least one title starts with, for the A–Z strip.
    public private(set) var letters: [String] = []

    public var activeFilterCount: Int {
        [genre != nil, decade != nil, resolution != .any, rating != nil, filter != .all].filter { $0 }.count
    }

    public func clearFilters() {
        genre = nil; decade = nil; resolution = .any; rating = nil; filter = .all
    }

    @ObservationIgnored private let key: String
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    private let pageSize = 120

    /// `presetSort` opens the grid in that order (e.g. newest first from a
    /// "Latest" row), remembered separately so the main page keeps its own.
    public init(libraryIds: [String], types: [ItemKind], presetSort: SortOrder? = nil) {
        self.libraryIds = libraryIds
        self.types = types
        let base = "browse.\(types.map(\.rawValue).joined())"
        self.key = presetSort.map { base + ".preset.\($0.rawValue)" } ?? base
        let d = UserDefaults.standard
        sort = SortOrder(rawValue: d.string(forKey: key + ".sort") ?? "") ?? presetSort ?? .title
        ascending = d.object(forKey: key + ".asc") as? Bool ?? (presetSort?.defaultAscending ?? true)
    }

    private func persist() {
        UserDefaults.standard.set(sort.rawValue, forKey: key + ".sort")
        UserDefaults.standard.set(ascending, forKey: key + ".asc")
    }

    public func reload() {
        loadTask?.cancel()
        items = []
        total = 0
        loadTask = Task { await loadMore() }
        lettersTask?.cancel()
        lettersTask = Task { await loadLetters() }
        Task { await loadFilters() }
    }

    /// Which letters have titles, with the current filters.
    private func loadLetters() async {
        if Connectivity.shared.isOffline {
            letters = Self.letters(from: items.map { $0.sortName ?? $0.name ?? "" })
            return
        }
        guard let client = Session.shared.client else { return }
        var names: [String] = []
        let ids: [String?] = libraryIds.isEmpty ? [nil] : libraryIds
        for id in ids {
            var q = JellyfinClient.ItemQuery(parentId: id, types: types)
            q.filter = filter
            q.genres = genre.map { [$0] } ?? []
            if let decade { q.years = Array(decade..<(decade + 10)) }
            q.resolution = resolution
            q.officialRatings = rating.map { [$0] } ?? []
            q.light = true
            guard let r = try? await client.items(q), !Task.isCancelled else { return }
            names += r.items.map { $0.sortName ?? $0.name ?? "" }
        }
        letters = Self.letters(from: names)
    }

    static func letters(from names: [String]) -> [String] {
        var found = Set<String>()
        for n in names {
            guard let c = n.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).uppercased().first else { continue }
            found.insert(("A"..."Z").contains(String(c)) ? String(c) : "#")
        }
        return (found.contains("#") ? ["#"] : []) + found.filter { $0 != "#" }.sorted()
    }

    public func loadIfNeeded() async {
        if items.isEmpty && !isLoading { await loadMore() }
        if letters.isEmpty && lettersTask == nil {
            lettersTask = Task { await loadLetters() }
        }
        // Genres and ratings: refetched when stale or after the server
        // reported library changes, so newly added genres appear.
        let stale = filtersLoadedAt.map { Date().timeIntervalSince($0) > 300 || LibraryStore.shared.libraryChangedAt > $0 } ?? true
        if genres.isEmpty || stale { await loadFilters() }
    }

    @ObservationIgnored private var filtersLoadedAt: Date?

    public func loadFilters() async {
        guard !Connectivity.shared.isOffline, let client = Session.shared.client else { return }
        var g = Set<String>(), r = Set<String>()
        for id in libraryIds {
            if let f = try? await client.itemFilters(parentId: id, types: types) {
                g.formUnion(f.genres); r.formUnion(f.ratings)
            }
            g.formUnion((try? await client.genres(parentId: id, types: types)) ?? [])
        }
        guard !Task.isCancelled else { return }
        genres = g.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        ratings = r.sorted()
        filtersLoadedAt = Date()
        DebugLog.write("[Library] filters: \(genres.count) genres, \(ratings.count) ratings")
    }

    public func loadMoreIfNeeded(current item: BaseItem) {
        guard !isLoading, items.count < total,
              let i = items.firstIndex(where: { $0.id == item.id }), i >= items.count - 30 else { return }
        Task { await loadMore() }
    }

    /// Libraries are merged: with one library it's a straight page; with
    /// several, each page pulls from every library and is re-sorted.
    public func loadMore() async {
        if Connectivity.shared.isOffline {
            loadDownloaded()
            return
        }
        guard let client = Session.shared.client, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        var batch: [BaseItem] = []
        var count = 0
        let ids: [String?] = libraryIds.isEmpty ? [nil] : libraryIds
        for id in ids {
            var q = JellyfinClient.ItemQuery(parentId: id, types: types)
            q.sort = sort
            q.ascending = ascending
            q.filter = filter
            q.genres = genre.map { [$0] } ?? []
            if let decade { q.years = Array(decade..<(decade + 10)) }
            q.resolution = resolution
            q.officialRatings = rating.map { [$0] } ?? []
            q.limit = pageSize
            q.startIndex = ids.count == 1 ? items.count : nil
            if ids.count > 1 { q.limit = nil }
            do {
                let r = try await client.items(q)
                batch += r.items
                count += r.totalRecordCount ?? r.items.count
            } catch {
                self.error = error.localizedDescription
                return
            }
        }
        if Task.isCancelled { return }
        if ids.count > 1 {
            batch = sortLocally(batch)
            items = batch
        } else {
            items += batch
        }
        total = count
        error = nil
    }

    /// Offline: the same list built from what's downloaded, with the same
    /// sort and filters applied locally.
    private func loadDownloaded() {
        let dl = DownloadManager.shared
        var list: [BaseItem] = []
        if types.contains(.movie) || types.contains(.video) { list += OfflineCatalog.movies }
        if types.contains(.series) { list += OfflineCatalog.series }
        if let genre { list = list.filter { $0.genres?.contains(genre) ?? false } }
        if let decade { list = list.filter { ($0.productionYear ?? 0) >= decade && ($0.productionYear ?? 0) < decade + 10 } }
        if let rating { list = list.filter { $0.officialRating == rating } }
        switch resolution {
        case .any: break
        case .uhd: list = list.filter { ($0.primaryVideoStream?.width ?? 0) >= 3200 }
        case .hd: list = list.filter { ($0.primaryVideoStream?.width ?? 0) >= 1200 }
        case .sd: list = list.filter { ($0.primaryVideoStream?.width ?? 0) < 1200 }
        }
        switch filter {
        case .all: break
        case .unwatched: list = list.filter { !$0.isPlayed }
        case .watched: list = list.filter(\.isPlayed)
        case .favourites: list = list.filter(\.isFavorite)
        case .inProgress: list = list.filter { $0.progress != nil }
        }
        items = sortLocally(list)
        total = items.count
        letters = Self.letters(from: items.map { $0.sortName ?? $0.name ?? "" })
        let all = OfflineCatalog.movies + OfflineCatalog.series
        _ = dl
        genres = Array(Set(all.flatMap { $0.genres ?? [] })).sorted()
        ratings = Array(Set(all.compactMap(\.officialRating))).sorted()
        error = nil
    }

    /// A–Z jump within the list: finds where `letter` starts (nil = top),
    /// loads pages down to it, then calls `scroll` with that item's id.
    /// Rapid calls (dragging along the strip) cancel the previous one.
    public func jump(to letter: String?, scroll: @escaping @MainActor (String) -> Void) {
        jumpTask?.cancel()
        jumpTask = Task {
            guard let letter else {
                if let first = items.first { scroll(first.id) }
                return
            }
            if let i = localIndex(of: letter), i < items.count, items.count >= total || i < items.count - 1 {
                scroll(items[i].id)
                return
            }
            // Ask the server how many titles sort before the letter.
            guard libraryIds.count <= 1, let client = Session.shared.client else { return }
            var q = JellyfinClient.ItemQuery(parentId: libraryIds.first, types: types)
            q.filter = filter
            q.genres = genre.map { [$0] } ?? []
            if let decade { q.years = Array(decade..<(decade + 10)) }
            q.resolution = resolution
            q.officialRatings = rating.map { [$0] } ?? []
            q.before = letter
            q.limit = 0
            guard let count = try? await client.items(q).totalRecordCount, !Task.isCancelled else { return }
            while items.count <= count && items.count < total && !Task.isCancelled {
                let before = items.count
                await loadMore()
                if items.count == before { break }
            }
            guard !Task.isCancelled, !items.isEmpty else { return }
            scroll(items[min(count, items.count - 1)].id)
        }
    }

    /// First loaded item whose sort name starts at or after the letter.
    private func localIndex(of letter: String) -> Int? {
        let l = letter.lowercased()
        return items.firstIndex { item in
            let key = (item.sortName ?? item.name ?? "").lowercased()
            return key >= l
        }
    }

    private func sortLocally(_ list: [BaseItem]) -> [BaseItem] {
        let sorted: [BaseItem]
        switch sort {
        case .title: sorted = list.sorted { ($0.sortName ?? $0.name ?? "").localizedStandardCompare($1.sortName ?? $1.name ?? "") == .orderedAscending }
        case .dateAdded: sorted = list.sorted { ($0.dateCreated ?? .distantPast) < ($1.dateCreated ?? .distantPast) }
        case .releaseDate: sorted = list.sorted { ($0.premiereDate ?? .distantPast) < ($1.premiereDate ?? .distantPast) }
        case .rating: sorted = list.sorted { ($0.communityRating ?? 0) < ($1.communityRating ?? 0) }
        case .runtime: sorted = list.sorted { ($0.runTimeTicks ?? 0) < ($1.runTimeTicks ?? 0) }
        case .lastPlayed: sorted = list.sorted { ($0.userData?.lastPlayedDate ?? .distantPast) < ($1.userData?.lastPlayedDate ?? .distantPast) }
        case .random: return list.shuffled()
        }
        return ascending ? sorted : sorted.reversed()
    }
}

/// Recent searches (last 10).
public enum SearchHistory {
    private static let key = "cinera.searchHistory"
    public static var items: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    public static func add(_ term: String) {
        let t = term.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return }
        var list = items.filter { $0.caseInsensitiveCompare(t) != .orderedSame }
        list.insert(t, at: 0)
        UserDefaults.standard.set(Array(list.prefix(10)), forKey: key)
    }
    public static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}
