import Foundation

public enum JellyfinError: LocalizedError, Sendable {
    case invalidURL
    case http(Int)
    case unauthorized
    case decoding(String)
    case message(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "That server address doesn't look right."
        case .http(let c): return "The server returned an error (\(c))."
        case .unauthorized: return "Incorrect username or password."
        case .decoding(let m): return "Unexpected response from server. \(m)"
        case .message(let m): return m
        }
    }
}

/// Fields requested for most item lists. Kept lean: media streams are only
/// fetched on detail pages.
public enum ItemFields {
    public static let list = "SortName,PrimaryImageAspectRatio,Overview,Genres,DateCreated,ParentId,MediaSourceCount,ProductionYear,OfficialRating,CommunityRating,RunTimeTicks,ChildCount,RecursiveItemCount,Status"
    public static let detail = list + ",People,Studios,Taglines,MediaSources,MediaStreams,Chapters,Trickplay,ProviderIds,CriticRating,OriginalTitle,EndDate,PremiereDate,RemoteTrailers,LocalTrailerCount,SpecialFeatureCount,ProductionLocations"
    public static let episode = list + ",MediaSources,MediaStreams,Trickplay,Chapters,PremiereDate,ProviderIds"
}

public enum SortOrder: String, CaseIterable, Identifiable, Sendable, Codable {
    case title = "SortName"
    case dateAdded = "DateCreated"
    case releaseDate = "PremiereDate"
    case rating = "CommunityRating"
    case runtime = "Runtime"
    case lastPlayed = "DatePlayed"
    case random = "Random"

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .title: return "Title"
        case .dateAdded: return "Date Added"
        case .releaseDate: return "Release Date"
        case .rating: return "Rating"
        case .runtime: return "Runtime"
        case .lastPlayed: return "Last Watched"
        case .random: return "Random"
        }
    }
    /// Natural direction: A–Z ascending, everything else newest/highest first.
    public var defaultAscending: Bool { self == .title || self == .runtime }
}

public enum ResolutionFilter: String, CaseIterable, Identifiable, Sendable, Codable {
    case any, uhd, hd, sd
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .any: return "Any Resolution"
        case .uhd: return "4K"
        case .hd: return "HD"
        case .sd: return "SD"
        }
    }
}

public enum WatchFilter: String, CaseIterable, Identifiable, Sendable, Codable {
    case all, unwatched, watched, favourites, inProgress
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .all: return "All"
        case .unwatched: return "Unwatched"
        case .watched: return "Watched"
        case .favourites: return "Favourites"
        case .inProgress: return "In Progress"
        }
    }
}

/// Thin async wrapper around the Jellyfin REST API (10.9+).
public struct JellyfinClient: Sendable {
    public let baseURL: URL
    public let token: String?
    public let userId: String?
    let deviceName: String

    public init(baseURL: URL, token: String?, userId: String?, deviceName: String) {
        self.baseURL = baseURL
        self.token = token
        self.userId = userId
        self.deviceName = deviceName
    }

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.waitsForConnectivity = false
        cfg.httpMaximumConnectionsPerHost = 6
        // Library data changes constantly: never answer from a cache.
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()

    public var authHeader: String { AppIdentity.authHeader(token: token, deviceName: deviceName) }

    // MARK: Core

    func url(_ path: String, _ query: [String: String?] = [:]) throws -> URL {
        guard var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { throw JellyfinError.invalidURL }
        comps.path = (comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path) + path
        let items = query.compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }
        if !items.isEmpty { comps.queryItems = items.sorted { $0.name < $1.name } }
        guard let u = comps.url else { throw JellyfinError.invalidURL }
        return u
    }

    private func request(_ method: String, _ path: String, _ query: [String: String?] = [:], body: Data? = nil) throws -> URLRequest {
        var req = URLRequest(url: try url(path, query))
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    @discardableResult
    private func send(_ req: URLRequest) async throws -> Data {
        let (data, response) = try await Self.session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw JellyfinError.http(-1) }
        if http.statusCode == 401 {
            if token != nil { await MainActor.run { Session.shared.handleSessionExpired() } }
            throw JellyfinError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else { throw JellyfinError.http(http.statusCode) }
        await MainActor.run { Connectivity.shared.noteServerReachable() }
        return data
    }

    private func get<T: Decodable>(_ path: String, _ query: [String: String?] = [:], as: T.Type = T.self) async throws -> T {
        let data = try await send(try request("GET", path, query))
        return try decode(data)
    }

    private func post<T: Decodable>(_ path: String, _ query: [String: String?] = [:], body: some Encodable, as: T.Type = T.self) async throws -> T {
        let data = try await send(try request("POST", path, query, body: try JellyfinCoding.encoder.encode(body)))
        return try decode(data)
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try JellyfinCoding.decoder.decode(T.self, from: data) }
        catch { throw JellyfinError.decoding(String(describing: error).prefix(200).description) }
    }

    private var uid: String {
        get throws {
            guard let userId else { throw JellyfinError.message("Not signed in.") }
            return userId
        }
    }

    // MARK: Auth

    public func publicInfo() async throws -> PublicSystemInfo {
        try await get("/System/Info/Public")
    }

    /// Public info plus the base URL the server actually answered on, after
    /// following redirects (e.g. http → https, or a reverse proxy adding a
    /// path). Signing in must use that final URL: a POST that gets redirected
    /// turns into a GET and the server answers 404.
    public func discoverBase() async throws -> (URL, PublicSystemInfo) {
        let req = try request("GET", "/System/Info/Public")
        let (data, response) = try await Self.session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw JellyfinError.http(-1) }
        guard (200..<300).contains(http.statusCode) else { throw JellyfinError.http(http.statusCode) }
        let info: PublicSystemInfo = try decode(data)
        guard info.id != nil || info.version != nil else { throw JellyfinError.message("Not a Jellyfin server.") }
        var base = baseURL
        if let final = http.url, var comps = URLComponents(url: final, resolvingAgainstBaseURL: false) {
            let suffix = "/System/Info/Public"
            if let r = comps.path.range(of: suffix, options: [.caseInsensitive, .backwards]) {
                comps.path = String(comps.path[..<r.lowerBound])
            }
            comps.query = nil
            comps.fragment = nil
            if let u = comps.url { base = u }
        }
        return (base, info)
    }

    struct AuthBody: Encodable { let username: String; let pw: String }

    public func authenticate(username: String, password: String) async throws -> AuthenticationResult {
        try await post("/Users/AuthenticateByName", body: AuthBody(username: username, pw: password))
    }

    public func quickConnectEnabled() async throws -> Bool {
        try await get("/QuickConnect/Enabled")
    }

    public func quickConnectInitiate() async throws -> QuickConnectResult {
        let data = try await send(try request("POST", "/QuickConnect/Initiate"))
        return try decode(data)
    }

    public func quickConnectState(secret: String) async throws -> QuickConnectResult {
        try await get("/QuickConnect/Connect", ["secret": secret])
    }

    /// Approves a Quick Connect code with this (signed-in) client's token.
    @discardableResult
    public func quickConnectAuthorize(code: String) async throws -> Bool {
        let data = try await send(try request("POST", "/QuickConnect/Authorize", ["code": code, "userId": userId]))
        return (try? JellyfinCoding.decoder.decode(Bool.self, from: data)) ?? true
    }

    struct SecretBody: Encodable { let secret: String }

    public func authenticateQuickConnect(secret: String) async throws -> AuthenticationResult {
        try await post("/Users/AuthenticateWithQuickConnect", body: SecretBody(secret: secret))
    }

    public func currentUser() async throws -> UserDto {
        try await get("/Users/Me")
    }

    public func logout() async throws {
        try await send(try request("POST", "/Sessions/Logout"))
    }

    // MARK: Library

    public func userViews() async throws -> [BaseItem] {
        let r: ItemsResponse = try await get("/UserViews", ["userId": try uid])
        return r.items
    }

    public struct ItemQuery: Sendable {
        public var parentId: String?
        public var types: [ItemKind] = []
        public var recursive = true
        public var sort: SortOrder = .title
        public var ascending = true
        public var filter: WatchFilter = .all
        public var genres: [String] = []
        public var searchTerm: String?
        public var limit: Int?
        public var startIndex: Int?
        public var fields = ItemFields.list
        /// Names only (no images or user data): for working out A–Z letters.
        public var light = false
        public var ids: [String]?
        public var hasTrickplay: Bool?
        public var years: [Int] = []
        public var officialRatings: [String] = []
        public var resolution: ResolutionFilter = .any
        public var startsFrom: String?
        /// Only items whose sort name is before this (used to count position).
        public var before: String?

        public init(parentId: String? = nil, types: [ItemKind] = []) {
            self.parentId = parentId
            self.types = types
        }
    }

    /// Shows sort by when an episode was last added, matching the
    /// "Latest" rows, rather than when the show itself first appeared.
    private static func sortBy(_ q: ItemQuery) -> String {
        switch q.sort {
        case .title: return "SortName"
        case .dateAdded where q.types == [.series]: return "DateLastContentAdded,DateCreated,SortName"
        default: return "\(q.sort.rawValue),SortName"
        }
    }

    public func items(_ q: ItemQuery) async throws -> ItemsResponse {
        var query: [String: String?] = [
            "userId": try uid,
            "parentId": q.parentId,
            "recursive": q.recursive ? "true" : "false",
            "sortBy": Self.sortBy(q),
            "sortOrder": q.ascending ? "Ascending" : "Descending",
            "fields": q.fields,
            "enableImageTypes": "Primary,Backdrop,Thumb,Logo",
            "imageTypeLimit": "1",
            "searchTerm": q.searchTerm,
            "limit": q.limit.map(String.init),
            "startIndex": q.startIndex.map(String.init),
            "ids": q.ids?.joined(separator: ","),
        ]
        if !q.types.isEmpty { query["includeItemTypes"] = q.types.map(\.rawValue).joined(separator: ",") }
        if !q.genres.isEmpty { query["genres"] = q.genres.joined(separator: "|") }
        if !q.years.isEmpty { query["years"] = q.years.map(String.init).joined(separator: ",") }
        if !q.officialRatings.isEmpty { query["officialRatings"] = q.officialRatings.joined(separator: "|") }
        switch q.resolution {
        case .any: break
        case .uhd: query["is4K"] = "true"
        case .hd: query["isHd"] = "true"
        case .sd: query["isHd"] = "false"
        }
        if let l = q.startsFrom { query["nameStartsWithOrGreater"] = l }
        if let l = q.before { query["nameLessThan"] = l }
        switch q.filter {
        case .all: break
        case .unwatched: query["filters"] = "IsUnplayed"
        case .watched: query["filters"] = "IsPlayed"
        case .favourites: query["filters"] = "IsFavorite"
        case .inProgress: query["filters"] = "IsResumable"
        }
        if q.light {
            query["fields"] = "SortName"
            query["enableImages"] = "false"
            query["enableUserData"] = "false"
            query["enableImageTypes"] = nil
        }
        var r: ItemsResponse = try await get("/Items", query)
        r.items = r.items.shotFiltered
        return r
    }

    public func item(_ id: String) async throws -> BaseItem {
        try await get("/Items/\(id)", ["userId": try uid, "fields": ItemFields.detail])
    }

    public func resume(parentId: String? = nil, limit: Int = 20) async throws -> [BaseItem] {
        let r: ItemsResponse = try await get("/UserItems/Resume", [
            "userId": try uid, "limit": String(limit), "parentId": parentId, "mediaTypes": "Video",
            "fields": ItemFields.list, "enableImageTypes": "Primary,Backdrop,Thumb,Logo",
            "imageTypeLimit": "1",
        ])
        return r.items.shotFiltered
    }

    public func nextUp(seriesId: String? = nil, parentId: String? = nil, limit: Int = 20) async throws -> [BaseItem] {
        let r: ItemsResponse = try await get("/Shows/NextUp", [
            "userId": try uid, "limit": String(limit), "seriesId": seriesId, "parentId": parentId,
            "fields": ItemFields.list, "enableResumable": "false", "enableRewatching": "false",
            "enableImageTypes": "Primary,Backdrop,Thumb,Logo", "imageTypeLimit": "1",
        ])
        return r.items.shotFiltered
    }

    public func latest(parentId: String? = nil, types: [ItemKind], limit: Int = 20) async throws -> [BaseItem] {
        let r: [BaseItem] = try await get("/Items/Latest", [
            "userId": try uid, "parentId": parentId, "limit": String(limit),
            "includeItemTypes": types.map(\.rawValue).joined(separator: ","),
            "fields": ItemFields.list, "groupItems": "true",
            "enableImageTypes": "Primary,Backdrop,Thumb,Logo", "imageTypeLimit": "1",
        ])
        return r.shotFiltered
    }

    public func seasons(seriesId: String) async throws -> [BaseItem] {
        let r: ItemsResponse = try await get("/Shows/\(seriesId)/Seasons", [
            "userId": try uid, "fields": ItemFields.list,
        ])
        return r.items
    }

    public func episodes(seriesId: String, seasonId: String? = nil) async throws -> [BaseItem] {
        let r: ItemsResponse = try await get("/Shows/\(seriesId)/Episodes", [
            "userId": try uid, "seasonId": seasonId, "fields": ItemFields.episode,
        ])
        return r.items
    }

    /// The episode after `episodeId`, if any.
    public func episode(after episodeId: String, seriesId: String) async throws -> BaseItem? {
        let r: ItemsResponse = try await get("/Shows/\(seriesId)/Episodes", [
            "userId": try uid, "startItemId": episodeId, "limit": "2", "fields": ItemFields.episode,
        ])
        return r.items.dropFirst().first
    }

    /// The episodes after this one, in order (across seasons).
    public func episodes(after episodeId: String, seriesId: String, limit: Int) async throws -> [BaseItem] {
        let r: ItemsResponse = try await get("/Shows/\(seriesId)/Episodes", [
            "userId": try uid, "startItemId": episodeId, "limit": String(limit + 1), "fields": ItemFields.episode,
        ])
        return Array(r.items.dropFirst())
    }

    public func similar(_ id: String, limit: Int = 16) async throws -> [BaseItem] {
        let r: ItemsResponse = try await get("/Items/\(id)/Similar", [
            "userId": try uid, "limit": String(limit), "fields": ItemFields.list,
        ])
        return r.items
    }

    public func genres(parentId: String?, types: [ItemKind]) async throws -> [String] {
        let r: ItemsResponse = try await get("/Genres", [
            "userId": try uid, "parentId": parentId,
            "includeItemTypes": types.map(\.rawValue).joined(separator: ","),
            "sortBy": "SortName",
        ])
        return r.items.compactMap(\.name)
    }

    public func search(_ term: String, limit: Int = 40) async throws -> [BaseItem] {
        var q = ItemQuery(types: [.movie, .series, .episode])
        q.searchTerm = term
        q.limit = limit
        q.sort = .title
        return try await items(q).items
    }

    /// Films and shows a person appears in, newest first.
    public func personItems(_ personId: String) async throws -> [BaseItem] {
        let r: ItemsResponse = try await get("/Items", [
            "userId": try uid, "personIds": personId, "recursive": "true",
            "includeItemTypes": "Movie,Series", "sortBy": "PremiereDate,SortName", "sortOrder": "Descending",
            "fields": ItemFields.list, "enableImageTypes": "Primary,Backdrop,Thumb", "imageTypeLimit": "1",
        ])
        return r.items
    }

    /// Items inside a collection (box set), in release order.
    public func collectionItems(_ id: String) async throws -> [BaseItem] {
        let r: ItemsResponse = try await get("/Items", [
            "userId": try uid, "parentId": id, "sortBy": "PremiereDate,ProductionYear,SortName",
            "sortOrder": "Ascending", "fields": ItemFields.list,
            "enableImageTypes": "Primary,Backdrop,Thumb,Logo", "imageTypeLimit": "1",
        ])
        return r.items.shotFiltered
    }

    // MARK: Playlists (watchlist)

    public func findPlaylist(named name: String) async throws -> BaseItem? {
        let r: ItemsResponse = try await get("/Items", [
            "userId": try uid, "includeItemTypes": "Playlist", "recursive": "true", "searchTerm": name,
        ])
        return r.items.first { $0.name == name }
    }

    struct NewPlaylist: Encodable { let name: String; let ids: [String]; let userId: String; let mediaType: String }
    struct Created: Decodable { let id: String }

    public func createPlaylist(named name: String, ids: [String], mediaType: String = "Video") async throws -> String {
        let created: Created = try await post("/Playlists", body: NewPlaylist(name: name, ids: ids, userId: try uid, mediaType: mediaType))
        return created.id
    }

    /// Video playlists (the hidden "Watchlist" one has its own page).
    public func playlists() async throws -> [BaseItem] {
        let r: ItemsResponse = try await get("/Items", [
            "userId": try uid, "includeItemTypes": "Playlist", "recursive": "true",
            "sortBy": "SortName", "fields": "ChildCount,Overview,DateCreated,PrimaryImageAspectRatio",
            "enableImageTypes": "Primary,Backdrop,Thumb", "imageTypeLimit": "1",
        ])
        // Music-only playlists belong in a music app (such as Bolera).
        // Imported playlist files (.m3u beside an album) come in as
        // "Unknown", so anything not marked Video is checked for videos.
        let candidates = r.items.filter { $0.name != Watchlist.playlistName && $0.mediaType != "Audio" }
        let unsure = candidates.filter { $0.mediaType != "Video" }.map(\.id)
        var noVideo = Set<String>()
        await withTaskGroup(of: (String, Bool).self) { group in
            for id in unsure {
                group.addTask { (id, (try? await self.playlistHasVideo(id)) ?? true) }
            }
            for await (id, has) in group where !has { noVideo.insert(id) }
        }
        let shown = candidates.filter { !noVideo.contains($0.id) }
        #if DEBUG
        DebugLog.write("[Playlists] showing \(shown.map(\.displayName)), hid \(noVideo.count) without video")
        #endif
        return shown
    }

    /// Whether a playlist holds any video (checks the first 100 entries).
    func playlistHasVideo(_ id: String) async throws -> Bool {
        let r: ItemsResponse = try await get("/Playlists/\(id)/Items", ["userId": try uid, "limit": "100", "enableImages": "false"])
        return r.items.contains { $0.isPlayable }
    }

    public func playlistItems(_ id: String) async throws -> [BaseItem] {
        let r: ItemsResponse = try await get("/Playlists/\(id)/Items", [
            "userId": try uid, "fields": ItemFields.list,
            "enableImageTypes": "Primary,Backdrop,Thumb,Logo", "imageTypeLimit": "1",
        ])
        return r.items.shotFiltered
    }

    public func addToPlaylist(_ id: String, itemIds: [String]) async throws {
        try await send(try request("POST", "/Playlists/\(id)/Items", ["ids": itemIds.joined(separator: ","), "userId": try uid]))
    }

    public func removeFromPlaylist(_ id: String, entryIds: [String]) async throws {
        try await send(try request("DELETE", "/Playlists/\(id)/Items", ["entryIds": entryIds.joined(separator: ",")]))
    }

    /// Films and episodes watched (fully or partly), most recent first.
    public func watchHistory(limit: Int = 150) async throws -> [BaseItem] {
        async let played: ItemsResponse = get("/Items", [
            "userId": try uid, "recursive": "true", "includeItemTypes": "Movie,Episode",
            "filters": "IsPlayed", "sortBy": "DatePlayed", "sortOrder": "Descending", "limit": String(limit),
            "fields": ItemFields.list, "enableImageTypes": "Primary,Backdrop,Thumb", "imageTypeLimit": "1",
        ])
        async let partial: ItemsResponse = get("/Items", [
            "userId": try uid, "recursive": "true", "includeItemTypes": "Movie,Episode",
            "filters": "IsResumable", "sortBy": "DatePlayed", "sortOrder": "Descending", "limit": "60",
            "fields": ItemFields.list, "enableImageTypes": "Primary,Backdrop,Thumb", "imageTypeLimit": "1",
        ])
        let all = try await played.items + partial.items
        var seen = Set<String>()
        return all.filter { seen.insert($0.id).inserted && $0.userData?.lastPlayedDate != nil }
            .sorted { ($0.userData?.lastPlayedDate ?? .distantPast) > ($1.userData?.lastPlayedDate ?? .distantPast) }
    }

    /// Moves an entry (by its playlist item id) to a new position.
    public func movePlaylistItem(_ id: String, entryId: String, to index: Int) async throws {
        try await send(try request("POST", "/Playlists/\(id)/Items/\(entryId)/Move/\(index)"))
    }

    public func renamePlaylist(_ id: String, name: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["Name": name])
        try await send(try request("POST", "/Playlists/\(id)", body: body))
    }

    public func deleteItem(_ id: String) async throws {
        try await send(try request("DELETE", "/Items/\(id)"))
    }

    public func localTrailers(_ id: String) async throws -> [BaseItem] {
        try await get("/Items/\(id)/LocalTrailers", ["userId": try uid, "fields": ItemFields.episode])
    }

    public func specialFeatures(_ id: String) async throws -> [BaseItem] {
        try await get("/Items/\(id)/SpecialFeatures", ["userId": try uid, "fields": ItemFields.episode])
    }

    /// Genres and ratings worked out from the items themselves, so a genre
    /// shows as soon as a title has it (the /Genres list only gains it after
    /// the server's next library scan).
    public func itemFilters(parentId: String?, types: [ItemKind]) async throws -> (genres: [String], ratings: [String]) {
        struct R: Decodable { let genres: [String]?; let officialRatings: [String]? }
        let r: R = try await get("/Items/Filters", [
            "userId": try uid, "parentId": parentId,
            "includeItemTypes": types.map(\.rawValue).joined(separator: ","),
        ])
        return (r.genres ?? [], r.officialRatings ?? [])
    }

    /// Every genre in a library: the server's list plus any on titles that
    /// the server hasn't listed yet.
    public func allGenres(parentId: String?, types: [ItemKind]) async -> [String] {
        async let listed = try? genres(parentId: parentId, types: types)
        async let used = try? itemFilters(parentId: parentId, types: types)
        let all = Set((await listed ?? []) + ((await used)?.genres ?? []))
        return all.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    public func officialRatings(parentId: String?) async throws -> [String] {
        struct R: Decodable { let officialRatings: [String]? }
        let r: R = try await get("/Items/Filters", ["userId": try uid, "parentId": parentId])
        return r.officialRatings ?? []
    }

    public func chapterImageURL(itemId: String, index: Int, tag: String?, width: Int = 400) -> URL? {
        try? url("/Items/\(itemId)/Images/Chapter/\(index)", ["fillWidth": String(width), "quality": "85", "tag": tag])
    }

    /// Intro, credits and recap timings. Jellyfin's media segments first
    /// (10.10+, filled by a segment provider such as Intro Skipper); if that
    /// has nothing, the Intro Skipper plugin's own endpoints (older setups).
    public func mediaSegments(_ itemId: String) async throws -> [MediaSegment] {
        var found: [MediaSegment] = []
        do {
            let r: SegmentsResponse = try await get("/MediaSegments/\(itemId)")
            found = r.items
        } catch {
            DebugLog.write("[Segments] /MediaSegments failed: \(error.localizedDescription)")
        }
        if found.isEmpty { found = await introSkipperSegments(itemId) }
        DebugLog.write("[Segments] \(itemId): \(found.map { "\($0.type) \(Int($0.start))-\(Int($0.end))" }.joined(separator: ", "))")
        return found
    }

    private struct IntroSkipperTimestamp: Decodable {
        var valid: Bool?
        var introStart: Double?
        var introEnd: Double?
        enum CodingKeys: String, CodingKey { case valid = "Valid", introStart = "IntroStart", introEnd = "IntroEnd" }
    }

    private func introSkipperSegments(_ itemId: String) async -> [MediaSegment] {
        func seg(_ type: String, _ t: IntroSkipperTimestamp?) -> MediaSegment? {
            guard let t, t.valid != false, let a = t.introStart, let b = t.introEnd, b > a else { return nil }
            return MediaSegment(id: "\(itemId).\(type)", type: type,
                                startTicks: Int64(a * 10_000_000), endTicks: Int64(b * 10_000_000))
        }
        // Newer plugin: both intro and credits.
        if let r: [String: IntroSkipperTimestamp] = try? await get("/Episode/\(itemId)/IntroSkipperSegments") {
            let list = [seg("Intro", r["Introduction"]), seg("Outro", r["Credits"]),
                        seg("Recap", r["Recap"]), seg("Preview", r["Preview"])].compactMap { $0 }
            if !list.isEmpty { return list }
        }
        // Older plugin: intro only.
        if let t: IntroSkipperTimestamp = try? await get("/Episode/\(itemId)/IntroTimestamps/v1"), let s = seg("Intro", t) {
            return [s]
        }
        return []
    }

    // MARK: User data

    public func setFavourite(_ id: String, _ value: Bool) async throws {
        try await send(try request(value ? "POST" : "DELETE", "/UserFavoriteItems/\(id)", ["userId": try uid]))
    }

    public func setPlayed(_ id: String, _ value: Bool) async throws {
        try await send(try request(value ? "POST" : "DELETE", "/UserPlayedItems/\(id)", ["userId": try uid]))
    }

    struct UserDataBody: Encodable {
        var playbackPositionTicks: Int64?
        var played: Bool?
        var lastPlayedDate: Date?
    }

    /// Writes a resume position (used to sync offline viewing).
    public func updatePosition(_ id: String, ticks: Int64, played: Bool, at date: Date) async throws {
        let body = try JellyfinCoding.encoder.encode(UserDataBody(playbackPositionTicks: ticks, played: played, lastPlayedDate: date))
        try await send(try request("POST", "/UserItems/\(id)/UserData", ["userId": try uid], body: body))
    }

    // MARK: Playback

    public struct PlaybackInfoRequest: Encodable, Sendable {
        public var userId: String?
        public var maxStreamingBitrate: Int?
        public var startTimeTicks: Int64?
        public var audioStreamIndex: Int?
        public var subtitleStreamIndex: Int?
        public var mediaSourceId: String?
        public var deviceProfile: DeviceProfile
        public var enableDirectPlay = true
        public var enableDirectStream = true
        public var enableTranscoding = true
        public var allowVideoStreamCopy = true
        public var allowAudioStreamCopy = true
        public var autoOpenLiveStream = true

        public init(maxStreamingBitrate: Int? = nil, deviceProfile: DeviceProfile) {
            self.maxStreamingBitrate = maxStreamingBitrate
            self.deviceProfile = deviceProfile
        }
    }

    public func playbackInfo(_ itemId: String, _ body: PlaybackInfoRequest) async throws -> PlaybackInfoResponse {
        var b = body
        b.userId = try uid
        return try await post("/Items/\(itemId)/PlaybackInfo", ["userId": try uid], body: b)
    }

    public struct PlaybackReport: Encodable, Sendable {
        public var itemId: String
        public var mediaSourceId: String?
        public var playSessionId: String?
        public var positionTicks: Int64?
        public var isPaused: Bool?
        public var isMuted: Bool?
        public var playMethod: String?
        public var audioStreamIndex: Int?
        public var subtitleStreamIndex: Int?
        public var canSeek: Bool? = true
        public var failed: Bool?
        public var liveStreamId: String?

        public init(itemId: String) { self.itemId = itemId }
    }

    public func reportStart(_ r: PlaybackReport) async {
        _ = try? await send(try request("POST", "/Sessions/Playing", body: JellyfinCoding.encoder.encode(r)))
    }

    public func reportProgress(_ r: PlaybackReport) async {
        _ = try? await send(try request("POST", "/Sessions/Playing/Progress", body: JellyfinCoding.encoder.encode(r)))
    }

    public func reportStopped(_ r: PlaybackReport) async {
        _ = try? await send(try request("POST", "/Sessions/Playing/Stopped", body: JellyfinCoding.encoder.encode(r)))
    }

    // MARK: Subtitle search

    /// Subtitles the server's subtitle providers (e.g. the OpenSubtitles
    /// plugin) can find for a title. `language` is three letters ("eng").
    public func searchSubtitles(itemId: String, language: String) async throws -> [RemoteSubtitle] {
        try await get("/Items/\(itemId)/RemoteSearch/Subtitles/\(language)", ["isPerfectMatch": "false"])
    }

    /// Has the server download a found subtitle and attach it to the title.
    public func downloadSubtitle(itemId: String, subtitleId: String) async throws {
        // URLComponents percent-encodes the path itself.
        _ = try await send(try request("POST", "/Items/\(itemId)/RemoteSearch/Subtitles/\(subtitleId)"))
    }

    // MARK: Server administration

    public func isAdministrator() async throws -> Bool {
        struct Policy: Decodable { var isAdministrator: Bool? }
        struct Me: Decodable { var policy: Policy? }
        let me: Me = try await get("/Users/Me")
        return me.policy?.isAdministrator == true
    }

    public func activeSessions(within seconds: Int = 960) async throws -> [AdminSession] {
        try await get("/Sessions", ["activeWithinSeconds": String(seconds)])
    }

    /// Pause, Unpause or Stop on another session.
    public func sessionPlayback(_ sessionId: String, _ command: String) async throws {
        try await send(try request("POST", "/Sessions/\(sessionId)/Playing/\(command)"))
    }

    public func sendMessage(_ sessionId: String, header: String, text: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["Header": header, "Text": text, "TimeoutMs": 8000])
        try await send(try request("POST", "/Sessions/\(sessionId)/Message", body: body))
    }

    public func scheduledTasks() async throws -> [ServerTask] {
        try await get("/ScheduledTasks", ["isHidden": "false"])
    }

    public func startTask(_ id: String) async throws {
        try await send(try request("POST", "/ScheduledTasks/Running/\(id)"))
    }

    public func stopTask(_ id: String) async throws {
        try await send(try request("DELETE", "/ScheduledTasks/Running/\(id)"))
    }

    public func scanAllLibraries() async throws {
        try await send(try request("POST", "/Library/Refresh"))
    }

    public func systemInfo() async throws -> ServerSystemInfo {
        try await get("/System/Info")
    }

    public func activityLog(limit: Int = 40) async throws -> [ServerActivity] {
        struct R: Decodable { var items: [ServerActivity] }
        let r: R = try await get("/System/ActivityLog/Entries", ["limit": String(limit), "startIndex": "0"])
        return r.items
    }

    public func restartServer() async throws {
        try await send(try request("POST", "/System/Restart"))
    }

    // MARK: SyncPlay

    public func syncPlayGroups() async throws -> [SyncPlayGroup] {
        try await get("/SyncPlay/List")
    }

    /// Sends a SyncPlay request (New, Join, Leave, Pause, Unpause, Seek,
    /// Ready, Buffering, SetNewQueue, Ping…).
    public func syncPlay(_ action: String, _ body: [String: Any] = [:]) async throws {
        let data = try JSONSerialization.data(withJSONObject: body)
        _ = try await send(try request("POST", "/SyncPlay/\(action)", body: data))
    }

    /// The server's clock, for keeping playback in step:
    /// (when the request arrived, when the reply left).
    public func serverTime() async throws -> (received: Date, sent: Date) {
        struct R: Decodable { var requestReceptionTime: Date; var responseTransmissionTime: Date }
        let r: R = try await get("/GetUtcTime")
        return (r.requestReceptionTime, r.responseTransmissionTime)
    }

    /// The server's WebSocket, which delivers SyncPlay commands. Signs in
    /// with the Authorization header (servers can refuse `api_key`).
    public var socketRequest: URLRequest? {
        guard var c = URLComponents(url: (try? url("/socket", ["deviceId": AppIdentity.deviceId])) ?? baseURL,
                                    resolvingAgainstBaseURL: false) else { return nil }
        c.scheme = c.scheme == "https" ? "wss" : "ws"
        guard let u = c.url else { return nil }
        var r = URLRequest(url: u)
        r.setValue(authHeader, forHTTPHeaderField: "Authorization")
        return r
    }

    public func sessionCapabilities() async {
        // Media control lets this user's other devices stop playback here
        // when they take it over (handoff), and show a message.
        let body: [String: Any] = ["PlayableMediaTypes": ["Video"], "SupportedCommands": ["DisplayMessage"],
                                   "SupportsMediaControl": true]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        _ = try? await send(try request("POST", "/Sessions/Capabilities/Full", body: data))
    }

    // MARK: Live TV

    public struct LiveTVInfo: Decodable, Sendable {
        public var isEnabled: Bool?
        public var enabledUsers: [String]?
    }

    public func liveTVInfo() async throws -> LiveTVInfo {
        try await get("/LiveTv/Info")
    }

    /// Channels with what's on now.
    public func liveChannels(limit: Int = 500) async throws -> [LiveChannel] {
        struct R: Decodable { var items: [LiveChannel] }
        let r: R = try await get("/LiveTv/Channels", [
            "userId": try uid, "addCurrentProgram": "true", "enableUserData": "true", "limit": String(limit),
            "enableImageTypes": "Primary,Thumb", "imageTypeLimit": "1", "fields": "ChannelInfo,PrimaryImageAspectRatio",
            "sortBy": "SortName",
        ])
        return r.items
    }

    /// Programmes between two times, for some channels (nil = all).
    public func livePrograms(channelIds: [String]?, from: Date, to: Date) async throws -> [BaseItem] {
        try await liveProgramsWithFlags(channelIds: channelIds, from: from, to: to).items
    }

    /// Programmes, plus the ids of those that are part of a series (can be
    /// recorded as a series).
    public func liveProgramsWithFlags(channelIds: [String]?, from: Date, to: Date) async throws -> (items: [BaseItem], series: Set<String>) {
        struct Flag: Decodable { var id: String; var isSeries: Bool? }
        struct Flags: Decodable { var items: [Flag] }
        let f = ISO8601DateFormatter()
        let data = try await send(try request("GET", "/LiveTv/Programs", [
            "userId": try uid, "channelIds": channelIds?.joined(separator: ","),
            "maxStartDate": f.string(from: to), "minEndDate": f.string(from: from),
            "fields": "Overview,ChannelInfo", "enableImageTypes": "Primary,Thumb", "imageTypeLimit": "1",
            "sortBy": "StartDate", "limit": "3000",
        ]))
        let r: ItemsResponse = try decode(data)
        let flags: Flags? = try? decode(data)
        return (r.items, Set((flags?.items ?? []).filter { $0.isSeries == true }.map(\.id)))
    }

    public func liveSeriesTimers() async throws -> [LiveSeriesTimer] {
        struct R: Decodable { var items: [LiveSeriesTimer] }
        let r: R = try await get("/LiveTv/SeriesTimers", ["sortBy": "SortName"])
        return r.items
    }

    /// Records every episode of the series this programme belongs to.
    public func recordSeries(_ programId: String) async throws {
        let defaults = try await send(try request("GET", "/LiveTv/Timers/Defaults", ["programId": programId]))
        _ = try await send(try request("POST", "/LiveTv/SeriesTimers", body: defaults))
    }

    public func cancelSeriesTimer(_ id: String) async throws {
        _ = try await send(try request("DELETE", "/LiveTv/SeriesTimers/\(id)"))
    }

    public func liveRecordings() async throws -> [BaseItem] {
        let r: ItemsResponse = try await get("/LiveTv/Recordings", [
            "userId": try uid, "fields": ItemFields.list + ",ChannelInfo", "enableImageTypes": "Primary,Thumb,Backdrop",
            "imageTypeLimit": "1", "isInProgress": nil,
        ])
        return r.items
    }

    public func liveTimers() async throws -> [LiveTimer] {
        struct R: Decodable { var items: [LiveTimer] }
        let r: R = try await get("/LiveTv/Timers", ["isActive": nil, "isScheduled": "true"])
        return r.items
    }

    /// Schedules a recording with the server's default padding.
    public func recordProgram(_ programId: String) async throws {
        let defaults = try await send(try request("GET", "/LiveTv/Timers/Defaults", ["programId": programId]))
        var req = try request("POST", "/LiveTv/Timers", body: defaults)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        _ = try await send(req)
    }

    public func cancelTimer(_ id: String) async throws {
        _ = try await send(try request("DELETE", "/LiveTv/Timers/\(id)"))
    }

    public func closeLiveStream(_ id: String) async {
        _ = try? await send(try request("POST", "/LiveStreams/Close", ["liveStreamId": id]))
    }

    /// This device's playback session on the server (for conversion details).
    public func currentSession() async throws -> SessionInfo? {
        let list: [SessionInfo] = try await get("/Sessions", ["deviceId": AppIdentity.deviceId])
        return list.first
    }

    public struct UploadSubtitle: Encodable, Sendable {
        public var language: String
        public var format: String
        public var isForced: Bool
        public var isHearingImpaired: Bool
        /// The file, base64 encoded.
        public var data: String
    }

    /// Attaches a subtitle file to a title on the server.
    public func uploadSubtitle(itemId: String, _ body: UploadSubtitle) async throws {
        _ = try await send(try request("POST", "/Videos/\(itemId)/Subtitles", body: try JellyfinCoding.encoder.encode(body)))
    }

    /// Tells the server a conversion is still wanted (it stops conversions
    /// it hears nothing about for a while).
    public func pingTranscode(playSessionId: String) async {
        _ = try? await send(try request("POST", "/Sessions/Playing/Ping", ["playSessionId": playSessionId]))
    }

    public func stopTranscode(playSessionId: String) async {
        _ = try? await send(try request("DELETE", "/Videos/ActiveEncodings", [
            "deviceId": AppIdentity.deviceId, "playSessionId": playSessionId,
        ]))
    }

    // MARK: URLs

    /// Resolves a server-relative path (e.g. a TranscodingUrl) against the base URL.
    public func absolute(_ relative: String) -> URL? {
        if relative.hasPrefix("http") { return URL(string: relative) }
        return URL(string: baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + relative)
    }

    public func directPlayURL(itemId: String, source: MediaSource, playSessionId: String?) -> URL? {
        try? url("/Videos/\(itemId)/stream", [
            "static": "true", "mediaSourceId": source.id, "deviceId": AppIdentity.deviceId,
            "playSessionId": playSessionId, "tag": source.eTag, "api_key": token,
        ])
    }

    public func originalDownloadURL(itemId: String) -> URL? {
        try? url("/Items/\(itemId)/Download", ["api_key": token])
    }

    public func subtitleURL(itemId: String, sourceId: String, index: Int, format: String = "vtt") -> URL? {
        try? url("/Videos/\(itemId)/\(sourceId)/Subtitles/\(index)/0/Stream.\(format)", ["api_key": token])
    }

    public func trickplayTileURL(itemId: String, sourceId: String, width: Int, index: Int) -> URL? {
        try? url("/Videos/\(itemId)/Trickplay/\(width)/\(index).jpg", ["mediaSourceId": sourceId, "api_key": token])
    }

    public func personImageURL(_ p: Person, width: Int = 240) -> URL? {
        guard let tag = p.primaryImageTag else { return nil }
        return try? url("/Items/\(p.id)/Images/Primary", ["fillWidth": String(width), "quality": "90", "tag": tag])
    }

    public func imageURL(itemId: String, type: ImageType, tag: String?, width: Int, index: Int? = nil) -> URL? {
        var path = "/Items/\(itemId)/Images/\(type.path)"
        if let index { path += "/\(index)" }
        return try? url(path, ["fillWidth": String(width), "quality": "90", "tag": tag])
    }
}

extension Array where Element == BaseItem {
    /// Debug builds: `-shotExclude id1,id2` leaves titles out of every list
    /// (App Store screenshots of a demo server). Release: unchanged.
    var shotFiltered: [BaseItem] {
        parentalFiltered.debugShotFiltered
    }

    private var debugShotFiltered: [BaseItem] {
        #if DEBUG
        guard let ex = UserDefaults.standard.string(forKey: "shotExclude") else { return self }
        let ids = Set(ex.split(separator: ",").map(String.init))
        return filter { !ids.contains($0.id) && !ids.contains($0.seriesId ?? "") }
        #else
        return self
        #endif
    }
}
