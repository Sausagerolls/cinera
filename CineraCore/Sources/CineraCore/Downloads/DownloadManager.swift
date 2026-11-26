import Foundation
import Observation

/// Offline sync: downloads films and episodes (original or converted),
/// their text subtitles and artwork, and keeps Smart Sync rules up to date.
/// Uses a background URLSession so downloads continue when the app is closed.
@MainActor
@Observable
public final class DownloadManager {
    public static let shared = DownloadManager()

    public private(set) var records: [String: DownloadRecord] = [:]
    /// Series and season metadata, for browsing downloads offline.
    public private(set) var containers: [String: BaseItem] = [:]
    public private(set) var rules: [String: SyncRule] = [:]

    public var maxConcurrent = 2
    public var allowCellular: Bool {
        didSet { UserDefaults.standard.set(allowCellular, forKey: "dl.cellular") }
    }
    public var defaultQuality: DownloadQuality {
        didSet { UserDefaults.standard.set(defaultQuality.rawValue, forKey: "dl.quality") }
    }

    /// Set by the iOS app delegate; called when background events finish.
    @ObservationIgnored public var backgroundCompletionHandler: (() -> Void)?

    @ObservationIgnored private let delegate = DownloadDelegate()
    @ObservationIgnored private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.background(withIdentifier: "com.giantmushroom.cinera.downloads")
        cfg.isDiscretionary = false
        cfg.allowsCellularAccess = true
        #if os(iOS)
        cfg.sessionSendsLaunchEvents = true
        #endif
        cfg.httpMaximumConnectionsPerHost = 4
        cfg.timeoutIntervalForResource = 60 * 60 * 24
        return URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
    }()
    /// Fallback session used when a background transfer hasn't produced a
    /// byte after a while (seen with on-the-fly conversions). Only runs while
    /// the app is open.
    @ObservationIgnored private lazy var foregroundSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 60 * 60 * 24
        return URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
    }()
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    @ObservationIgnored private var startedAt: [String: Date] = [:]
    @ObservationIgnored private var usingForeground: Set<String> = []
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    // MARK: Paths

    /// App-private storage: manifest, resume data, and the default location for media.
    nonisolated public static let appDirectory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }()

    /// A user-chosen folder (Mac Pro feature, e.g. an external drive).
    nonisolated(unsafe) private static var customDirectory: URL? = {
        guard let data = UserDefaults.standard.data(forKey: "dl.folderBookmark") else { return nil }
        var stale = false
        #if os(macOS)
        let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
        _ = url?.startAccessingSecurityScopedResource()
        return url
        #else
        return nil
        #endif
    }()

    /// Where media, subtitles and artwork are stored.
    nonisolated public static var directory: URL { customDirectory ?? appDirectory }
    public static var usesCustomFolder: Bool { customDirectory != nil }

    private static var manifestURL: URL { appDirectory.appendingPathComponent("manifest.json") }
    private static func resumeURL(_ id: String) -> URL { appDirectory.appendingPathComponent("\(id).resume") }

    /// Only Smart Sync while charging on Wi-Fi (Pro).
    public var syncOnlyWhenCharging: Bool {
        didSet { UserDefaults.standard.set(syncOnlyWhenCharging, forKey: "dl.chargingOnly") }
    }

    private struct Manifest: Codable {
        var records: [String: DownloadRecord]
        var containers: [String: BaseItem]
        var rules: [String: SyncRule]
    }

    private init() {
        allowCellular = UserDefaults.standard.bool(forKey: "dl.cellular")
        syncOnlyWhenCharging = UserDefaults.standard.bool(forKey: "dl.chargingOnly")
        defaultQuality = DownloadQuality(rawValue: UserDefaults.standard.integer(forKey: "dl.quality")) ?? .original
        if let data = try? Data(contentsOf: Self.manifestURL),
           let m = try? JellyfinCoding.decoder.decode(Manifest.self, from: data) {
            records = m.records
            containers = m.containers
            rules = m.rules
        }
        // Anything mid-flight when the app quit: reattach to its background
        // task if it still exists, otherwise queue it again.
        session.getAllTasks { [weak self] existing in
            let ids = existing.compactMap { t -> (String, URLSessionDownloadTask)? in
                guard let d = t as? URLSessionDownloadTask, let id = t.taskDescription else { return nil }
                return (id, d)
            }
            Task { @MainActor in
                guard let self else { return }
                for (id, t) in ids {
                    self.tasks[id] = t
                    self.startedAt[id] = Date()
                    DebugLog.write("[Download] reattached \(id) state=\(t.state.rawValue) received=\(t.countOfBytesReceived)")
                }
                for (id, r) in self.records where r.state.isActive && self.tasks[id] == nil {
                    self.records[id]?.state = .queued
                }
                self.pump()
                if !self.activeDownloads.isEmpty { self.startWatchdog() }
            }
        }
    }

    private func save() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            let m = Manifest(records: records, containers: containers, rules: rules)
            if let data = try? JellyfinCoding.encoder.encode(m) {
                try? data.write(to: Self.manifestURL, options: .atomic)
            }
        }
    }

    // MARK: Queries

    public func record(for id: String) -> DownloadRecord? { records[id] }
    public func state(for id: String) -> DownloadState? { records[id]?.state }
    public func isDownloaded(_ id: String) -> Bool { records[id]?.isComplete == true }

    public func localFile(for id: String) -> URL? {
        guard let r = records[id], r.isComplete, let f = r.fileName else { return nil }
        let url = Self.directory.appendingPathComponent(f)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func localSubtitles(for id: String) -> [SubtitleOption] {
        (records[id]?.subtitles ?? []).map {
            SubtitleOption(streamIndex: $0.streamIndex, label: $0.label, language: $0.language,
                           isForced: $0.isForced, isText: true,
                           url: Self.directory.appendingPathComponent($0.fileName))
        }
    }

    public func localArtwork(for id: String, type: ImageType) -> URL? {
        let name = records[id]?.artwork[type.rawValue] ?? containerArtwork[id]?[type.rawValue]
        guard let name else { return nil }
        return Self.directory.appendingPathComponent(name)
    }

    private var containerArtwork: [String: [String: String]] {
        get { (UserDefaults.standard.dictionary(forKey: "dl.containerArt") as? [String: [String: String]]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "dl.containerArt") }
    }

    /// Downloads belong to the server they came from; lists show only the
    /// signed-in server's (or everything when the server id is unknown).
    private func belongs(_ r: DownloadRecord) -> Bool {
        guard let mine = Session.shared.serverId, let theirs = r.item.serverId else { return true }
        return mine == theirs
    }
    private var visibleRecords: [DownloadRecord] { records.values.filter(belongs) }

    public var downloadedMovies: [DownloadRecord] {
        visibleRecords.filter { $0.item.isMovie || ($0.item.type == .video) }.sorted { $0.addedAt > $1.addedAt }
    }

    /// Shows with at least one download, as series items.
    public var downloadedSeries: [BaseItem] {
        let ids = Set(visibleRecords.compactMap(\.seriesId))
        return ids.compactMap { id in
            containers[id] ?? records.values.first { $0.seriesId == id }.map {
                var s = BaseItem(id: id, name: $0.item.seriesName, type: .series)
                s.imageTags = $0.item.seriesPrimaryImageTag.map { ["Primary": $0] }
                return s
            }
        }.sorted { ($0.name ?? "") < ($1.name ?? "") }
    }

    public func episodes(forSeries id: String) -> [DownloadRecord] {
        visibleRecords.filter { $0.seriesId == id }.sorted {
            ($0.item.parentIndexNumber ?? 0, $0.item.indexNumber ?? 0) < ($1.item.parentIndexNumber ?? 0, $1.item.indexNumber ?? 0)
        }
    }

    public func downloadedCount(forSeries id: String) -> Int {
        records.values.filter { $0.seriesId == id && $0.isComplete }.count
    }

    public var activeDownloads: [DownloadRecord] {
        records.values.filter { $0.state.isActive }.sorted { $0.addedAt < $1.addedAt }
    }

    public var totalBytes: Int64 {
        records.values.filter(\.isComplete).reduce(0) { $0 + max($1.bytesWritten, 0) }
    }

    public static var availableBytes: Int64? {
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    public func nextDownloadedEpisode(after item: BaseItem) -> BaseItem? {
        guard let sid = item.seriesId else { return nil }
        let eps = episodes(forSeries: sid).filter(\.isComplete).map(\.item)
        guard let i = eps.firstIndex(where: { $0.id == item.id }), i + 1 < eps.count else { return nil }
        return eps[i + 1]
    }

    /// Keeps the offline copy's watch state current.
    public func notePosition(_ id: String, position: TimeInterval, played: Bool) {
        guard records[id] != nil else { return }
        var ud = records[id]!.item.userData ?? UserItemData()
        ud.playbackPositionTicks = played ? 0 : position.ticks
        ud.played = played || (ud.played ?? false)
        if let rt = records[id]!.item.runtime, rt > 0 { ud.playedPercentage = played ? nil : position / rt * 100 }
        records[id]!.item.userData = ud
        save()
        if played, let sid = records[id]!.seriesId, rules[sid]?.deleteWatched == true {
            Task { await applyRules() }
        }
    }

    // MARK: Sharing

    /// What the Mac serves to the iPhone (completed titles only).
    public func shareSnapshot() -> MediaShare.Library {
        let done = records.values.filter { $0.isComplete && localFile(for: $0.id) != nil }
        let titles = done.map { r in
            MediaShare.Title(item: r.item, fileExtension: (r.fileName as NSString?)?.pathExtension ?? "mp4",
                             subtitles: r.subtitles, artwork: Array(r.artwork.keys))
        }
        let seriesIds = Set(done.compactMap(\.seriesId))
        var host = "Mac"
        #if os(macOS)
        host = Host.current().localizedName ?? "Mac"
        #endif
        return MediaShare.Library(name: host, titles: titles,
                                  containers: seriesIds.compactMap { containers[$0] })
    }

    // MARK: Enqueue

    /// Downloads one film or episode.
    public func download(_ item: BaseItem, quality: DownloadQuality? = nil, fromRule: Bool = false) {
        guard item.isPlayable else { return }
        if let r = records[item.id], !isFailed(r) { return }
        let q = quality ?? defaultQuality
        records[item.id] = DownloadRecord(item: item, quality: q, state: .queued, progress: 0,
                                          bytesWritten: 0, bytesExpected: q.estimatedSize(for: item),
                                          fileName: nil, subtitles: [], artwork: [:], addedAt: Date(),
                                          fromRule: fromRule)
        save()
        pump()
    }

    private func isFailed(_ r: DownloadRecord) -> Bool {
        if case .failed = r.state { return true }
        return false
    }

    /// Syncs a show according to `request`. Returns the number of episodes queued.
    @discardableResult
    public func sync(_ request: SyncRequest, series: BaseItem? = nil) async throws -> Int {
        guard let client = Session.shared.client else { throw JellyfinError.message("Not connected.") }
        if let series { storeContainer(series, client: client) }
        else if containers[request.seriesId] == nil, let s = try? await client.item(request.seriesId) {
            storeContainer(s, client: client)
        }

        let episodes = try await resolveEpisodes(request, client: client)
        for e in episodes { download(e, quality: request.quality, fromRule: request.keepSynced) }

        if request.keepSynced {
            let seasons: [String]?
            if case .seasons(let ids) = request.scope { seasons = ids } else { seasons = nil }
            rules[request.seriesId] = SyncRule(seriesId: request.seriesId,
                                               seriesName: containers[request.seriesId]?.name ?? "Show",
                                               seasonIds: seasons, unwatchedOnly: request.unwatchedOnly,
                                               limit: request.limit, quality: request.quality,
                                               deleteWatched: request.unwatchedOnly || request.limit != nil)
            save()
        }
        return episodes.count
    }

    private func resolveEpisodes(_ request: SyncRequest, client: JellyfinClient) async throws -> [BaseItem] {
        var eps: [BaseItem]
        switch request.scope {
        case .episodes(let list):
            eps = list
        case .series:
            eps = try await client.episodes(seriesId: request.seriesId)
        case .seasons(let ids):
            eps = try await client.episodes(seriesId: request.seriesId).filter { ids.contains($0.seasonId ?? "") }
        }
        eps = eps.filter { $0.locationType != "Virtual" }
        if request.unwatchedOnly || request.limit != nil { eps = eps.filter { !$0.isPlayed } }
        if let limit = request.limit { eps = Array(eps.prefix(limit)) }
        return eps
    }

    public func setRule(_ rule: SyncRule?) {
        guard let rule else { return }
        rules[rule.seriesId] = rule
        save()
        Task { await applyRules() }
    }

    public func removeRule(seriesId: String) {
        rules[seriesId] = nil
        save()
    }

    /// Re-evaluates every Smart Sync rule: queues new episodes, removes
    /// watched ones the rule no longer wants. Pro only.
    public func applyRules() async {
        guard ProStore.shared.isPro, let client = Session.shared.client, !Connectivity.shared.isOffline else { return }
        if syncOnlyWhenCharging && (!PowerState.isCharging || Connectivity.shared.isExpensive) { return }
        for rule in rules.values {
            let req = SyncRequest(seriesId: rule.seriesId,
                                  scope: rule.seasonIds.map { .seasons($0) } ?? .series,
                                  unwatchedOnly: rule.unwatchedOnly, limit: rule.limit,
                                  quality: rule.quality, keepSynced: false)
            guard let wanted = try? await resolveEpisodes(req, client: client) else { continue }
            let wantedIds = Set(wanted.map(\.id))
            for e in wanted where records[e.id] == nil { download(e, quality: rule.quality, fromRule: true) }
            if rule.deleteWatched {
                for r in episodes(forSeries: rule.seriesId) where r.fromRule && !wantedIds.contains(r.id) && r.item.isPlayed {
                    delete(r.id)
                }
            }
        }
    }

    // MARK: Control

    public func delete(_ id: String) {
        tasks[id]?.cancel()
        tasks[id] = nil
        if let r = records[id] {
            let fm = FileManager.default
            if let f = r.fileName { try? fm.removeItem(at: Self.directory.appendingPathComponent(f)) }
            for s in r.subtitles { try? fm.removeItem(at: Self.directory.appendingPathComponent(s.fileName)) }
            for a in r.artwork.values { try? fm.removeItem(at: Self.directory.appendingPathComponent(a)) }
        }
        records[id] = nil
        try? FileManager.default.removeItem(at: Self.resumeURL(id))
        if let sid = containersToPrune() { containers[sid] = nil }
        save()
        pump()
    }

    private func containersToPrune() -> String? {
        let used = Set(records.values.compactMap(\.seriesId))
        return containers.keys.first { containers[$0]?.isSeries == true && !used.contains($0) && rules[$0] == nil }
    }

    public func deleteSeries(_ seriesId: String) {
        removeRule(seriesId: seriesId)
        for r in episodes(forSeries: seriesId) { delete(r.id) }
        containers[seriesId] = nil
        save()
    }

    public func deleteSeason(_ seasonId: String) {
        for r in records.values where r.item.seasonId == seasonId { delete(r.id) }
    }

    public func deleteWatched() {
        for r in records.values where r.isComplete && r.item.isPlayed { delete(r.id) }
    }

    public func deleteAll() {
        for id in Array(records.keys) { delete(id) }
        rules.removeAll()
        containers.removeAll()
        save()
    }

    public func retry(_ id: String) {
        guard records[id] != nil else { return }
        let resume = Self.resumeURL(id)
        if records[id]?.state == .paused, let data = try? Data(contentsOf: resume) {
            try? FileManager.default.removeItem(at: resume)
            let task = session.downloadTask(withResumeData: data)
            task.taskDescription = id
            tasks[id] = task
            records[id]?.state = .downloading
            task.resume()
            save()
            return
        }
        records[id]?.state = .queued
        records[id]?.progress = 0
        save()
        pump()
    }

    public func pause(_ id: String) {
        let url = Self.resumeURL(id)
        tasks[id]?.cancel(byProducingResumeData: { data in
            if let data { try? data.write(to: url) }
        })
        tasks[id] = nil
        records[id]?.state = .paused
        save()
        pump()
    }

    #if os(macOS)
    /// Moves every download to a new folder (e.g. an external drive) and
    /// stores it there from now on. Pass nil to go back to the default.
    public func moveDownloads(to folder: URL?) throws {
        let fm = FileManager.default
        let target = folder ?? Self.appDirectory
        if let folder {
            _ = folder.startAccessingSecurityScopedResource()
            let bookmark = try folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmark, forKey: "dl.folderBookmark")
        } else {
            UserDefaults.standard.removeObject(forKey: "dl.folderBookmark")
        }
        let old = Self.directory
        guard old.standardizedFileURL != target.standardizedFileURL else { return }
        var names: [String] = []
        for r in records.values {
            if let f = r.fileName { names.append(f) }
            names += r.subtitles.map(\.fileName) + Array(r.artwork.values)
        }
        names += containerArtwork.values.flatMap { Array($0.values) }
        for n in Set(names) {
            let from = old.appendingPathComponent(n), to = target.appendingPathComponent(n)
            guard fm.fileExists(atPath: from.path) else { continue }
            try? fm.removeItem(at: to)
            try fm.moveItem(at: from, to: to)
        }
        Self.customDirectory = folder
    }
    #endif

    // MARK: Queue

    private func pump() {
        guard !Connectivity.shared.offlineMode else { return }
        let running = records.values.filter { $0.state == .preparing || $0.state == .downloading }.count
        guard running < maxConcurrent else { return }
        let next = records.values.filter { $0.state == .queued }.sorted { $0.addedAt < $1.addedAt }
        for r in next.prefix(maxConcurrent - running) {
            records[r.id]?.state = .preparing
            Task { await start(r.id) }
        }
    }

    private func start(_ id: String) async {
        guard let record = records[id], let client = Session.shared.client else {
            records[id]?.state = .queued
            return
        }
        do {
            let (url, ext, expected) = try await resolveSource(record, client: client)
            var req = URLRequest(url: url)
            req.setValue(client.authHeader, forHTTPHeaderField: "Authorization")
            req.allowsCellularAccess = allowCellular
            let foreground = usingForeground.contains(id)
            let task = (foreground ? foregroundSession : session).downloadTask(with: req)
            task.taskDescription = id
            tasks[id] = task
            startedAt[id] = Date()
            DebugLog.write("[Download] start \(id) \(ext) quality=\(record.quality.rawValue) \(foreground ? "foreground" : "background")")
            startWatchdog()
            records[id]?.fileName = "\(id).\(ext)"
            records[id]?.bytesExpected = expected
            records[id]?.state = .downloading
            task.resume()
            save()
            await fetchExtras(id: id, client: client)
        } catch {
            records[id]?.state = .failed(error.localizedDescription)
            save()
            pump()
        }
    }

    /// Picks the original file when AVPlayer can play it within the chosen
    /// quality, otherwise a server-converted MP4.
    private func resolveSource(_ r: DownloadRecord, client: JellyfinClient) async throws -> (URL, String, Int64) {
        let bitrate = r.quality == .original ? 120_000_000 : r.quality.rawValue
        // With mpv available, originals keep their container (MKV etc.).
        let keepAny = r.quality == .original && PlaybackSettings.shared.engine != .native
        var req = JellyfinClient.PlaybackInfoRequest(deviceProfile: DeviceProfile.make(
            bitrate: bitrate, purpose: keepAny ? .downloadAny : .download,
            maxWidth: r.quality.maxWidth, stereo: r.quality.stereo))
        req.maxStreamingBitrate = bitrate
        req.autoOpenLiveStream = false
        let info = try await client.playbackInfo(r.item.id, req)
        guard let source = info.mediaSources.first else { throw JellyfinError.message("No media found.") }
        records[r.id]?.item.mediaSources = [source]

        if source.supportsDirectPlay == true, let url = client.originalDownloadURL(itemId: r.item.id) {
            let ext = (source.container ?? "mp4").split(separator: ",").first.map(String.init) ?? "mp4"
            return (url, ext, source.size ?? r.quality.estimatedSize(for: r.item))
        }
        guard let t = source.transcodingUrl, let url = client.absolute(t) else {
            throw JellyfinError.message("The server can't convert this file.")
        }
        let q = r.quality == .original ? DownloadQuality.high : r.quality
        return (url, "mp4", q.estimatedSize(for: r.item))
    }

    /// Subtitles (text only) and artwork, so the title browses and plays
    /// fully offline.
    private func fetchExtras(id: String, client: JellyfinClient) async {
        guard let r = records[id] else { return }
        let source = r.item.mediaSources?.first
        var subs: [LocalSubtitle] = []
        for s in source?.subtitleStreams ?? [] where s.isTextSubtitleStream ?? false {
            guard let sid = source?.id, let url = client.subtitleURL(itemId: id, sourceId: sid, index: s.index, format: "vtt"),
                  let data = try? await URLSession.shared.data(from: url).0, !data.isEmpty else { continue }
            let name = "\(id).sub\(s.index).vtt"
            try? data.write(to: Self.directory.appendingPathComponent(name))
            subs.append(LocalSubtitle(streamIndex: s.index, label: s.label, language: s.language,
                                      isForced: s.isForced ?? false, fileName: name))
        }
        records[id]?.subtitles = subs

        var art: [String: String] = [:]
        for type in [ImageType.primary, .backdrop, .logo, .thumb] {
            if let name = await saveImage(r.item.imageURL(type, width: type == .backdrop ? 1920 : 800), name: "\(id).\(type.rawValue).jpg") {
                art[type.rawValue] = name
            }
        }
        records[id]?.artwork = art
        save()
    }

    private func storeContainer(_ item: BaseItem, client: JellyfinClient) {
        containers[item.id] = item
        save()
        Task {
            var art: [String: String] = [:]
            for type in [ImageType.primary, .backdrop, .logo] {
                if let name = await saveImage(item.imageURL(type, width: type == .backdrop ? 1920 : 800), name: "\(item.id).\(type.rawValue).jpg") {
                    art[type.rawValue] = name
                }
            }
            containerArtwork[item.id] = art
        }
    }

    private func saveImage(_ url: URL?, name: String) async -> String? {
        guard let url, !url.isFileURL, let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        try? data.write(to: Self.directory.appendingPathComponent(name))
        return name
    }

    /// Restarts transfers that are stuck at zero bytes on the normal
    /// (foreground) session, and logs why.
    private func startWatchdog() {
        guard watchdog == nil else { return }
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self else { return }
                let stuck = self.records.values.filter { r in
                    r.state == .downloading && r.bytesWritten == 0 && !self.usingForeground.contains(r.id)
                        && (self.startedAt[r.id].map { Date().timeIntervalSince($0) > 40 } ?? false)
                }
                for r in stuck {
                    DebugLog.write("[Download] \(r.id) stuck at 0 bytes, retrying on foreground session")
                    self.tasks[r.id]?.cancel()
                    self.tasks[r.id] = nil
                    self.usingForeground.insert(r.id)
                    self.records[r.id]?.state = .queued
                }
                if !stuck.isEmpty { self.pump() }
                if self.activeDownloads.isEmpty { self.watchdog = nil; return }
            }
        }
    }

    fileprivate func waiting(id: String) {
        DebugLog.write("[Download] \(id) waiting for connectivity")
        records[id]?.waitingForNetwork = true
    }

    // MARK: Delegate callbacks

    fileprivate func progress(id: String, written: Int64, expected: Int64) {
        guard records[id] != nil else { return }
        let total = expected > 0 ? expected : records[id]!.bytesExpected
        records[id]?.waitingForNetwork = false
        records[id]?.bytesWritten = written
        if expected > 0 { records[id]?.bytesExpected = expected }
        records[id]?.progress = total > 0 ? min(Double(written) / Double(total), 0.99) : 0
    }

    fileprivate func finished(id: String, staged: URL?, status: Int, error: String?) {
        tasks[id] = nil
        startedAt[id] = nil
        usingForeground.remove(id)
        DebugLog.write("[Download] finished \(id) status=\(status) error=\(error ?? "-")")
        guard records[id] != nil else {
            if let staged { try? FileManager.default.removeItem(at: staged) }
            return
        }
        if let staged, (200..<300).contains(status), let name = records[id]?.fileName {
            let dest = Self.directory.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: dest)
            do {
                try FileManager.default.moveItem(at: staged, to: dest)
                let size = (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                records[id]?.bytesWritten = size
                records[id]?.bytesExpected = size
                records[id]?.progress = 1
                records[id]?.state = .completed
            } catch {
                records[id]?.state = .failed(error.localizedDescription)
            }
        } else if let staged {
            try? FileManager.default.removeItem(at: staged)
            records[id]?.state = .failed(status == 403 ? "Your Jellyfin account isn't allowed to download (403)." : "Server error \(status)")
        } else if records[id]?.state != .paused {
            records[id]?.state = .failed(error ?? "Download failed")
        }
        save()
        pump()
    }

    fileprivate func backgroundEventsFinished() {
        backgroundCompletionHandler?()
        backgroundCompletionHandler = nil
    }
}

/// URLSession delegate. File moves must happen before the callback returns,
/// so the download is staged synchronously, then handed to the main actor.
private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var lastTick: [String: Date] = [:]
    private let lock = NSLock()

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription else { return }
        lock.lock()
        let now = Date()
        let due = now.timeIntervalSince(lastTick[id] ?? .distantPast) > 0.5
        if due { lastTick[id] = now }
        lock.unlock()
        guard due else { return }
        Task { @MainActor in
            DownloadManager.shared.progress(id: id, written: totalBytesWritten, expected: totalBytesExpectedToWrite)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        let staged = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let moved = (try? FileManager.default.moveItem(at: location, to: staged)) != nil
        Task { @MainActor in
            DownloadManager.shared.finished(id: id, staged: moved ? staged : nil, status: status, error: nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let id = task.taskDescription else { return }
        if (error as NSError).code == NSURLErrorCancelled { return }
        let message = error.localizedDescription
        Task { @MainActor in
            DownloadManager.shared.finished(id: id, staged: nil, status: 0, error: message)
        }
    }

    func urlSession(_ session: URLSession, taskIsWaitingForConnectivity task: URLSessionTask) {
        guard let id = task.taskDescription else { return }
        Task { @MainActor in DownloadManager.shared.waiting(id: id) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in DownloadManager.shared.backgroundEventsFinished() }
    }
}

// MARK: - Offline progress

/// Watch progress made while offline, sent to the server on reconnect.
public actor OfflineProgressQueue {
    public static let shared = OfflineProgressQueue()

    struct Entry: Codable { var position: TimeInterval; var played: Bool; var date: Date }

    private var pending: [String: Entry]
    private let url = DownloadManager.appDirectory.appendingPathComponent("pending-progress.json")

    init() {
        pending = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: url))) ?? [:]
    }

    public func record(itemId: String, position: TimeInterval, played: Bool) {
        pending[itemId] = Entry(position: position, played: played, date: Date())
        persist()
    }

    public func flush() async {
        guard !pending.isEmpty, let client = await Session.shared.client else { return }
        for (id, e) in pending {
            do {
                try await client.updatePosition(id, ticks: e.played ? 0 : e.position.ticks, played: e.played, at: e.date)
                pending[id] = nil
            } catch {
                break
            }
        }
        persist()
    }

    private func persist() {
        try? JSONEncoder().encode(pending).write(to: url, options: .atomic)
    }
}
