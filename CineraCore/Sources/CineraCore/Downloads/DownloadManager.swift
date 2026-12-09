import Foundation
import AVFoundation
#if os(iOS)
import UIKit
#endif
import Observation

/// Offline sync: downloads films and episodes (original or converted),
/// their text subtitles and artwork, and keeps Smart Sync rules up to date.
/// Uses a background URLSession so downloads continue when the app is closed.
@MainActor
@Observable
public final class DownloadManager {
    public static let shared = DownloadManager()

    public private(set) var records: [String: DownloadRecord] = [:] {
        didSet {
            #if DEBUG
            guard UserDefaults.standard.bool(forKey: "dl.traceStates") else { return }
            for (id, r) in records where oldValue[id]?.state != r.state {
                let caller = Thread.callStackSymbols.dropFirst(1).prefix(4).map { $0.split(separator: " ").dropFirst(3).prefix(1).joined() }
                DebugLog.write("[Download] trace \(id.prefix(6)) \(String(describing: oldValue[id]?.state)) -> \(r.state) via \(caller)")
            }
            #endif
        }
    }
    /// Series and season metadata, for browsing downloads offline.
    public private(set) var containers: [String: BaseItem] = [:]
    public private(set) var rules: [String: SyncRule] = [:]
    /// Saved playlist downloads (keep in sync / cycle out watched), by playlist id.
    public private(set) var playlistRules: [String: PlaylistSyncRule] = [:]

    /// How many titles download at the same time (1–6).
    public var maxConcurrent: Int {
        didSet {
            UserDefaults.standard.set(maxConcurrent, forKey: "dl.maxConcurrent")
            enforceLimit()
            pump()   // a higher limit starts queued downloads now
        }
    }
    public var allowCellular: Bool {
        didSet { UserDefaults.standard.set(allowCellular, forKey: "dl.cellular") }
    }

    /// Most space downloads may use, in GB (0 = no limit). Downloads that
    /// would go over it wait in the queue.
    public var storageLimitGB: Int = UserDefaults.standard.integer(forKey: "dl.storageLimitGB") {
        didSet {
            UserDefaults.standard.set(storageLimitGB, forKey: "dl.storageLimitGB")
            pump()
        }
    }
    public static let storageLimitChoices = [0, 5, 10, 25, 50, 100, 200, 500, 1000, 2000]
    public static func storageLimitLabel(_ gb: Int) -> String {
        gb == 0 ? "No Limit" : gb >= 1000 ? "\(gb / 1000) TB" : "\(gb) GB"
    }
    private var storageLimitBytes: Int64? { storageLimitGB > 0 ? Int64(storageLimitGB) * 1_000_000_000 : nil }

    /// Space taken by finished downloads plus what running ones will need.
    public var committedBytes: Int64 {
        records.values.reduce(0) { sum, r in
            switch r.state {
            case .completed: return sum + max(r.bytesWritten, 0)
            case .preparing, .downloading: return sum + max(r.bytesExpected, r.bytesWritten, 0)
            default: return sum
            }
        }
    }

    /// Queued downloads held back because they'd go over the space limit.
    public private(set) var heldForSpace: Set<String> = []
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
        cfg.httpMaximumConnectionsPerHost = 6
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

    /// Where older records (from before multiple folders) keep their files.
    nonisolated static var legacyDirectory: URL { customDirectory ?? appDirectory }

    // MARK: Folders

    /// Extra download folders (Mac, Pro). Inside Cinera is always available.
    public private(set) var folders: [DownloadFolder] = {
        guard let d = UserDefaults.standard.data(forKey: "dl.folders") else { return [] }
        return (try? JSONDecoder().decode([DownloadFolder].self, from: d)) ?? []
    }()
    /// Where new downloads go (nil = inside Cinera).
    public var defaultFolderId: String? = UserDefaults.standard.string(forKey: "dl.defaultFolder") {
        didSet { UserDefaults.standard.set(defaultFolderId, forKey: "dl.defaultFolder") }
    }
    @ObservationIgnored private var resolvedFolders: [String: URL] = [:]

    private func persistFolders() {
        if let d = try? JSONEncoder().encode(folders) { UserDefaults.standard.set(d, forKey: "dl.folders") }
    }

    /// The folder's location, with sandbox access started (nil if missing,
    /// e.g. a drive that isn't connected).
    public func url(ofFolder id: String) -> URL? {
        if id == DownloadFolder.appId { return Self.appDirectory }
        if let u = resolvedFolders[id] { return u }
        guard let f = folders.first(where: { $0.id == id }) else { return nil }
        var stale = false
        #if os(macOS)
        guard let u = try? URL(resolvingBookmarkData: f.bookmark, options: .withSecurityScope, relativeTo: nil,
                               bookmarkDataIsStale: &stale) else { return nil }
        _ = u.startAccessingSecurityScopedResource()
        #else
        guard let u = try? URL(resolvingBookmarkData: f.bookmark, bookmarkDataIsStale: &stale) else { return nil }
        #endif
        resolvedFolders[id] = u
        return u
    }

    /// Folder holding a record's files.
    func folderURL(_ r: DownloadRecord) -> URL {
        guard let id = r.folderId else { return Self.legacyDirectory }
        return url(ofFolder: id) ?? Self.appDirectory
    }

    #if os(macOS)
    public func addFolder(_ url: URL) throws {
        _ = url.startAccessingSecurityScopedResource()
        let bookmark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        let f = DownloadFolder(id: UUID().uuidString, name: url.lastPathComponent, bookmark: bookmark)
        folders.append(f)
        resolvedFolders[f.id] = url
        persistFolders()
    }
    #endif

    /// Number of downloads stored in a folder.
    public func downloadCount(inFolder id: String) -> Int {
        records.values.filter { ($0.folderId ?? DownloadFolder.appId) == id }.count
    }

    public func bytes(inFolder id: String) -> Int64 {
        records.values.filter { ($0.folderId ?? DownloadFolder.appId) == id && $0.isComplete }.reduce(0) { $0 + $1.bytesWritten }
    }

    /// Removes a folder from the list (only when nothing is stored in it).
    public func removeFolder(_ id: String) {
        guard id != DownloadFolder.appId, downloadCount(inFolder: id) == 0 else { return }
        folders.removeAll { $0.id == id }
        if let u = resolvedFolders.removeValue(forKey: id) { u.stopAccessingSecurityScopedResource() }
        if defaultFolderId == id { defaultFolderId = nil }
        persistFolders()
    }

    /// Older single custom folder → an entry in the folders list.
    private func migrateLegacyFolder() {
        guard let data = UserDefaults.standard.data(forKey: "dl.folderBookmark") else {
            let legacy = records.filter { $0.value.folderId == nil }.map(\.key)
            for id in legacy { records[id]?.folderId = DownloadFolder.appId }
            if !legacy.isEmpty { save() }
            return
        }
        let f = DownloadFolder(id: UUID().uuidString, name: Self.customDirectory?.lastPathComponent ?? "Downloads", bookmark: data)
        folders.append(f)
        if let u = Self.customDirectory { resolvedFolders[f.id] = u }
        defaultFolderId = f.id
        for (id, r) in records where r.folderId == nil { records[id]?.folderId = f.id }
        UserDefaults.standard.removeObject(forKey: "dl.folderBookmark")
        persistFolders()
        save()
    }

    private static var manifestURL: URL { appDirectory.appendingPathComponent("manifest.json") }
    nonisolated static func resumeURL(_ id: String) -> URL { appDirectory.appendingPathComponent("\(id).resume") }

    /// Only Smart Sync while charging on Wi-Fi (Pro).
    public var syncOnlyWhenCharging: Bool {
        didSet { UserDefaults.standard.set(syncOnlyWhenCharging, forKey: "dl.chargingOnly") }
    }

    private struct Manifest: Codable {
        var records: [String: DownloadRecord]
        var containers: [String: BaseItem]
        var rules: [String: SyncRule]
        var playlistRules: [String: PlaylistSyncRule]?
    }

    private init() {
        let saved = UserDefaults.standard.integer(forKey: "dl.maxConcurrent")
        maxConcurrent = saved == 0 ? 2 : min(max(saved, 1), 6)
        allowCellular = UserDefaults.standard.bool(forKey: "dl.cellular")
        syncOnlyWhenCharging = UserDefaults.standard.bool(forKey: "dl.chargingOnly")
        defaultQuality = DownloadQuality(rawValue: UserDefaults.standard.integer(forKey: "dl.quality")) ?? .original
        if let data = try? Data(contentsOf: Self.manifestURL),
           let m = try? JellyfinCoding.decoder.decode(Manifest.self, from: data) {
            records = m.records
            containers = m.containers
            rules = m.rules
            playlistRules = m.playlistRules ?? [:]
        }
        migrateLegacyFolder()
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
                    if t.state == .suspended, self.records[id]?.state == .downloading {
                        self.records[id]?.state = .queued
                    }
                    DebugLog.write("[Download] reattached \(id) state=\(t.state.rawValue) received=\(t.countOfBytesReceived)")
                }
                for (id, r) in self.records where r.state.isActive && self.tasks[id] == nil {
                    self.records[id]?.state = .queued
                }
                Self.cleanTemporaryFiles(activeTasks: ids.count)
                if self.allPaused { self.suspendRunning(reason: "all paused") }
                self.enforceLimit()
                self.pump()
                self.scheduleRetryWake()
                if !self.activeDownloads.isEmpty { self.startWatchdog() }
            }
        }
    }

    private func save() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            let m = Manifest(records: records, containers: containers, rules: rules, playlistRules: playlistRules)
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
        let url = folderURL(r).appendingPathComponent(f)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func localSubtitles(for id: String) -> [SubtitleOption] {
        guard let r = records[id] else { return [] }
        let dir = folderURL(r)
        return r.subtitles.map {
            SubtitleOption(streamIndex: $0.streamIndex, label: $0.label, language: $0.language,
                           isForced: $0.isForced, isText: true,
                           url: dir.appendingPathComponent($0.fileName))
        }
    }

    public func subtitleFile(for id: String, index: Int) -> URL? {
        guard let r = records[id], let s = r.subtitles.first(where: { $0.streamIndex == index }) else { return nil }
        return folderURL(r).appendingPathComponent(s.fileName)
    }

    public func localArtwork(for id: String, type: ImageType) -> URL? {
        if let r = records[id], let name = r.artwork[type.rawValue] {
            return folderURL(r).appendingPathComponent(name)
        }
        guard let name = containerArtwork[id]?[type.rawValue] else { return nil }
        // Show artwork lives inside Cinera (older ones in the legacy folder).
        let inApp = Self.appDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: inApp.path) ? inApp : Self.legacyDirectory.appendingPathComponent(name)
    }

    private var containerArtwork: [String: [String: String]] {
        get { (UserDefaults.standard.dictionary(forKey: "dl.containerArt") as? [String: [String: String]]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "dl.containerArt") }
    }

    /// Downloads belong to the server they came from; lists show only the
    /// signed-in server's (or everything when the server id is unknown).
    private func belongs(_ r: DownloadRecord) -> Bool {
        // Finished downloads on a drive that isn't connected stay hidden
        // until it's back (they'd be listed but couldn't play).
        if r.isComplete, !folderAvailable(r.folderId) { return false }
        guard let mine = Session.shared.serverId, let theirs = r.item.serverId else { return true }
        return mine == theirs
    }

    /// Whether a download folder can be reached right now.
    public func folderAvailable(_ id: String?) -> Bool {
        guard let id, id != DownloadFolder.appId else { return true }
        guard let u = url(ofFolder: id) else { return false }
        return FileManager.default.fileExists(atPath: u.path)
    }

    /// Re-checks folders (drives plugged in or removed).
    public func refreshFolders() {
        resolvedFolders.removeAll()
        folderRevision += 1
    }
    /// Bumped when folder availability may have changed, so lists refresh.
    public private(set) var folderRevision = 0
    private var visibleRecords: [DownloadRecord] {
        _ = folderRevision
        return records.values.filter(belongs)
    }

    public var downloadedMovies: [DownloadRecord] {
        visibleRecords.filter { $0.item.isMovie || ($0.item.type == .video) }.sorted { $0.addedAt > $1.addedAt }
    }

    /// Shows with at least one download, as series items.
    /// Shows with at least one *finished* episode (a show doesn't appear in
    /// the offline library while its first episode is still downloading).
    public var downloadedSeries: [BaseItem] {
        let ids = Set(visibleRecords.filter(\.isComplete).compactMap(\.seriesId))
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

    /// Finished downloads that can play in this folder set (for "Watch Downloads").
    public var playableCount: Int { records.values.filter { $0.isComplete && belongs($0) }.count }

    /// The page a download belongs on: its show for an episode, the film itself otherwise.
    public func page(for r: DownloadRecord) -> BaseItem {
        guard r.item.isEpisode, let sid = r.item.seriesId else { return r.item }
        return containers[sid] ?? BaseItem(id: sid, name: r.item.seriesName, type: .series)
    }

    /// Downloaded episodes of a show not watched yet (for the badge offline).
    public func unwatchedDownloadedCount(forSeries id: String) -> Int {
        episodes(forSeries: id).filter { r in
            r.isComplete && !(watchState[r.id]?.played ?? r.item.isPlayed)
        }.count
    }

    /// Bytes per second across all running downloads (0 when idle).
    public private(set) var currentSpeed: Double = 0
    @ObservationIgnored private var speedSample: (date: Date, bytes: Int64)?

    private func sampleSpeed() {
        let now = Date()
        let total = records.values.filter { $0.state == .downloading }.reduce(Int64(0)) { $0 + $1.bytesWritten }
        guard let last = speedSample else { speedSample = (now, total); return }
        let dt = now.timeIntervalSince(last.date)
        guard dt >= 1 else { return }
        let delta = max(Double(total - last.bytes), 0)
        // Smooth it so the figure doesn't jump around.
        currentSpeed = currentSpeed == 0 ? delta / dt : currentSpeed * 0.6 + (delta / dt) * 0.4
        speedSample = (now, total)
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
        let values = try? appDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    public func nextDownloadedEpisode(after item: BaseItem) -> BaseItem? {
        guard let sid = item.seriesId else { return nil }
        let eps = episodes(forSeries: sid).filter(\.isComplete).map(\.item)
        guard let i = eps.firstIndex(where: { $0.id == item.id }), i + 1 < eps.count else { return nil }
        return eps[i + 1]
    }

    /// Keeps the offline copy's watch state current.
    /// Watch state for titles played without a download record (streamed
    /// from the Mac while offline), so lists update before the server knows.
    public private(set) var watchState: [String: UserItemData] = {
        guard let d = UserDefaults.standard.data(forKey: "dl.watchState") else { return [:] }
        return (try? JellyfinCoding.decoder.decode([String: UserItemData].self, from: d)) ?? [:]
    }()

    /// Marked watched or unwatched by hand: set exactly (also episodes of a
    /// show or season marked as a whole).
    public func setWatched(_ id: String, _ played: Bool) {
        let ids = records.values.filter { $0.id == id || $0.seriesId == id || $0.item.seasonId == id }.map(\.id)
        for rid in ids {
            var ud = records[rid]!.item.userData ?? UserItemData()
            ud.played = played
            ud.playbackPositionTicks = 0
            ud.playedPercentage = nil
            records[rid]!.item.userData = ud
        }
        if var ud = watchState[id] {
            ud.played = played; ud.playbackPositionTicks = 0
            watchState[id] = ud
            if let d = try? JellyfinCoding.encoder.encode(watchState) { UserDefaults.standard.set(d, forKey: "dl.watchState") }
        }
        if !ids.isEmpty { save() }
    }

    /// Watch state from another device or the server: exactly as given
    /// (it can also make something unwatched again).
    public func applyWatch(_ id: String, position: TimeInterval, played: Bool, at date: Date) {
        var ud = (records[id]?.item.userData ?? watchState[id]) ?? UserItemData()
        ud.played = played
        ud.playbackPositionTicks = played ? 0 : position.ticks
        ud.lastPlayedDate = date
        if let rt = records[id]?.item.runtime, rt > 0 { ud.playedPercentage = played || position <= 0 ? nil : position / rt * 100 }
        if records[id] != nil {
            records[id]?.item.userData = ud
            save()
        } else {
            watchState[id] = ud
            if let d = try? JellyfinCoding.encoder.encode(watchState) { UserDefaults.standard.set(d, forKey: "dl.watchState") }
        }
    }

    public func notePosition(_ id: String, position: TimeInterval, played: Bool) {
        guard records[id] != nil else {
            var ud = watchState[id] ?? UserItemData()
            ud.playbackPositionTicks = played ? 0 : position.ticks
            ud.played = played || (ud.played ?? false)
            ud.lastPlayedDate = Date()
            watchState[id] = ud
            if let d = try? JellyfinCoding.encoder.encode(watchState) { UserDefaults.standard.set(d, forKey: "dl.watchState") }
            return
        }
        var ud = records[id]!.item.userData ?? UserItemData()
        ud.playbackPositionTicks = played ? 0 : position.ticks
        ud.played = played || (ud.played ?? false)
        if let rt = records[id]!.item.runtime, rt > 0 { ud.playedPercentage = played ? nil : position / rt * 100 }
        records[id]!.item.userData = ud
        save()
        if played, let sid = records[id]!.seriesId, rules[sid]?.deleteWatched == true {
            Task { await applyRules() }
        } else if played, (records[id]!.playlistIds ?? []).contains(where: { playlistRules[$0]?.removeWatched == true }) {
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
    public func download(_ item: BaseItem, quality: DownloadQuality? = nil, fromRule: Bool = false, playlistId: String? = nil) {
        guard item.isPlayable else { return }
        if let r = records[item.id], !isFailed(r) {
            // Already here: just note the playlist also wants it.
            if let playlistId, !(r.playlistIds ?? []).contains(playlistId) {
                records[item.id]?.playlistIds = (r.playlistIds ?? []) + [playlistId]
                save()
            }
            return
        }
        let q = quality ?? defaultQuality
        let keptPlaylists = records[item.id]?.playlistIds ?? []
        records[item.id] = DownloadRecord(item: item, quality: q, state: .queued, progress: 0,
                                          bytesWritten: 0, bytesExpected: q.estimatedSize(for: item),
                                          fileName: nil, subtitles: [], artwork: [:], addedAt: Date(),
                                          fromRule: fromRule, folderId: defaultFolderId ?? DownloadFolder.appId)
        let tags = Set(keptPlaylists + (playlistId.map { [$0] } ?? []))
        if !tags.isEmpty { records[item.id]?.playlistIds = Array(tags) }
        save()
        pump()
        // A single episode: keep its show and season (details and artwork)
        // too, so the show page works offline.
        if item.isEpisode, let client = Session.shared.client {
            let ids = [item.seriesId, item.seasonId].compactMap { $0 }.filter { containers[$0] == nil }
            if !ids.isEmpty {
                Task { for id in ids { if let full = try? await client.item(id) { storeContainer(full, client: client) } } }
            }
        }
    }

    private func isFailed(_ r: DownloadRecord) -> Bool {
        if case .failed = r.state { return true }
        return false
    }

    /// Syncs a show according to `request`. Returns the number of episodes queued.
    @discardableResult
    public func sync(_ request: SyncRequest, series: BaseItem? = nil) async throws -> Int {
        guard let client = Session.shared.client else { throw JellyfinError.message("Not connected.") }
        // Full details (overview, genres, cast) and artwork for offline.
        if let s = try? await client.item(request.seriesId) { storeContainer(s, client: client) }
        else if let series { storeContainer(series, client: client) }

        let episodes = try await resolveEpisodes(request, client: client)
        let saved = request.keepSynced || request.removeWatched
        for e in episodes { download(e, quality: request.quality, fromRule: saved) }

        if saved {
            let seasons: [String]?
            if case .seasons(let ids) = request.scope { seasons = ids } else { seasons = nil }
            var rule = SyncRule(seriesId: request.seriesId,
                                seriesName: containers[request.seriesId]?.name ?? "Show",
                                seasonIds: seasons, unwatchedOnly: request.unwatchedOnly,
                                limit: request.limit, quality: request.quality,
                                deleteWatched: request.removeWatched)
            rule.keepSynced = request.keepSynced
            rules[request.seriesId] = rule
            save()
            if request.removeWatched {
                let wanted = Set(episodes.map(\.id))
                for r in self.episodes(forSeries: request.seriesId) where r.fromRule && !wanted.contains(r.id) && r.item.isPlayed {
                    delete(r.id)
                }
            }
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

    // MARK: Playlists

    /// Downloads a playlist's items per `rule`; saves the rule when it keeps
    /// the playlist in sync or cycles out watched items (Pro). Returns how
    /// many were queued.
    @discardableResult
    public func downloadPlaylist(_ rule: PlaylistSyncRule) async throws -> Int {
        guard let client = Session.shared.client else { throw JellyfinError.message("Not connected.") }
        if rule.isSaved && ProStore.shared.isPro { playlistRules[rule.playlistId] = rule }
        else { playlistRules[rule.playlistId] = nil }
        save()
        let items = try await client.playlistItems(rule.playlistId)
        let wanted = rule.wanted(from: items)
        var queued = 0
        for item in wanted {
            if records[item.id] == nil || records[item.id].map(isFailed) == true { queued += 1 }
            download(item, quality: rule.quality, fromRule: rule.isSaved, playlistId: rule.playlistId)
        }
        if rule.removeWatched && ProStore.shared.isPro { cycleOut(rule, wanted: Set(wanted.map(\.id))) }
        return queued
    }

    #if DEBUG
    /// Screenshot hook: sample monitored items without downloading anything.
    public func debugAddMonitored() async {
        guard let client = Session.shared.client else { return }
        if let show = try? await client.latest(types: [.series], limit: 1).first {
            storeContainer(show, client: client)
            rules[show.id] = SyncRule(seriesId: show.id, seriesName: show.displayName, seasonIds: nil,
                                      unwatchedOnly: true, limit: 3, quality: .original, deleteWatched: true)
        }
        if let pl = try? await client.playlists().first {
            playlistRules[pl.id] = PlaylistSyncRule(playlistId: pl.id, name: pl.displayName, scope: .nextN, limit: 5,
                                                    quality: .original, keepSynced: true, removeWatched: true)
        }
        lastRulesCheck = Date().addingTimeInterval(-600)
    }
    #endif

    public func removePlaylistRule(_ playlistId: String) {
        playlistRules[playlistId] = nil
        save()
    }

    /// How many of a playlist's items are downloaded.
    public func activeCount(forPlaylist id: String) -> Int {
        records.values.filter { $0.state.isActive && ($0.playlistIds ?? []).contains(id) }.count
    }

    public func downloadedCount(forPlaylist id: String) -> Int {
        records.values.filter { $0.isComplete && ($0.playlistIds ?? []).contains(id) }.count
    }

    /// Removes watched items this playlist brought in and no longer wants
    /// (kept if another playlist or a show's Smart Sync still wants them,
    /// or you downloaded them yourself).
    private func cycleOut(_ rule: PlaylistSyncRule, wanted: Set<String>) {
        for r in records.values where (r.playlistIds ?? []).contains(rule.playlistId) && r.item.isPlayed && !wanted.contains(r.id) {
            let others = (r.playlistIds ?? []).filter { $0 != rule.playlistId }
            if others.isEmpty, r.fromRule, r.seriesId.flatMap({ rules[$0] }) == nil {
                DebugLog.write("[Download] playlist \(rule.name): removing watched \(r.id)")
                delete(r.id)
            } else {
                records[r.id]?.playlistIds = others
            }
        }
        save()
    }

    public func removeRule(seriesId: String) {
        rules[seriesId] = nil
        save()
    }

    /// Re-evaluates every Smart Sync rule: queues new episodes, removes
    /// watched ones the rule no longer wants. Pro only.
    /// What to save for a download's artwork. An episode's "primary" is its
    /// own still, not the show poster the display fallback would give.
    @MainActor
    static func artworkSource(_ item: BaseItem, _ type: ImageType, client: JellyfinClient) -> URL? {
        if item.isEpisode, type == .primary {
            return client.imageURL(itemId: item.id, type: .primary, tag: nil, width: 800)
        }
        return item.imageURL(type, width: type == .backdrop ? 1920 : 800)
    }

    /// Downloads saved before the fix kept the show poster as each episode's
    /// still: fetch the real stills once.
    public func repairEpisodeStills() async {
        guard !UserDefaults.standard.bool(forKey: "dl.stillsRepaired.v2"),
              let client = Session.shared.client, !Connectivity.shared.isOffline else { return }
        var fixed = 0, dropped = 0
        for r in records.values where r.item.isEpisode && r.isComplete && belongs(r) {
            let file = folderURL(r).appendingPathComponent("\(r.id).primary.jpg")
            if let url = client.imageURL(itemId: r.id, type: .primary, tag: nil, width: 800),
               let name = await saveImage(url, name: "\(r.id).primary.jpg", in: folderURL(r)) {
                records[r.id]?.artwork["primary"] = name
                fixed += 1
            } else {
                // No still of its own: drop the saved poster so the
                // episode falls back to the show's backdrop, as online.
                records[r.id]?.artwork["primary"] = nil
                try? FileManager.default.removeItem(at: file)
                dropped += 1
            }
            await ImageLoader.shared.forget(file)
        }
        save()
        DebugLog.write("[Download] episode stills repaired=\(fixed) dropped=\(dropped)")
        UserDefaults.standard.set(true, forKey: "dl.stillsRepaired.v2")
        LibraryStore.shared.noteUserDataChanged()
    }

    /// Saves intro/credits timings for downloads made before they were kept
    /// (and the player's latest copy), so skip buttons work offline.
    public func backfillSegments() async {
        guard let client = Session.shared.client, !Connectivity.shared.isOffline else { return }
        let missing = records.values.filter { $0.segments == nil && $0.item.isEpisode && belongs($0) }.map(\.id)
        for id in missing.prefix(200) {
            guard let segs = try? await client.mediaSegments(id) else { continue }
            records[id]?.segments = segs
        }
        if !missing.isEmpty { save() }
    }

    /// Saves a subtitle into a finished download so it plays offline
    /// (one found online, or a file the user added).
    public func addSubtitle(_ id: String, data: Data, streamIndex: Int, label: String,
                            language: String?, isForced: Bool, fileExtension: String = "vtt") {
        guard let r = records[id], r.isComplete, !data.isEmpty else { return }
        let name = "\(id).sub\(streamIndex).\(fileExtension)"
        do { try data.write(to: folderURL(r).appendingPathComponent(name)) }
        catch { DebugLog.write("[Download] subtitle save failed \(id): \(error.localizedDescription)"); return }
        records[id]?.subtitles.removeAll { $0.streamIndex == streamIndex }
        records[id]?.subtitles.append(LocalSubtitle(streamIndex: streamIndex, label: label, language: language,
                                                    isForced: isForced, fileName: name))
        save()
        DebugLog.write("[Download] subtitle added \(id) #\(streamIndex) \(label)")
    }

    /// Fetches text subtitles added on the server after a title was
    /// downloaded (from another device, the web app or a subtitle plugin).
    /// At most once a day.
    public func backfillSubtitles() async {
        let key = "dl.subsCheckedAt"
        guard let client = Session.shared.client, !Connectivity.shared.isOffline,
              Date().timeIntervalSince(UserDefaults.standard.object(forKey: key) as? Date ?? .distantPast) > 20 * 3600 else { return }
        UserDefaults.standard.set(Date(), forKey: key)
        var added = 0
        for r in records.values where r.isComplete && belongs(r) {
            guard let full = try? await client.item(r.id),
                  let source = full.mediaSources?.first(where: { $0.id == r.item.mediaSources?.first?.id }) ?? full.mediaSources?.first else { continue }
            let have = Set(r.subtitles.map(\.streamIndex))
            for s in source.subtitleStreams where (s.isTextSubtitleStream ?? false) && !have.contains(s.index) {
                guard let url = client.subtitleURL(itemId: r.id, sourceId: source.id, index: s.index, format: "vtt"),
                      let data = try? await URLSession.shared.data(from: url).0, !data.isEmpty else { continue }
                addSubtitle(r.id, data: data, streamIndex: s.index, label: s.label, language: s.language, isForced: s.isForced ?? false)
                added += 1
            }
        }
        if added > 0 { DebugLog.write("[Download] subtitles backfilled=\(added)") }
    }

    public func noteSegments(_ id: String, _ segs: [MediaSegment]) {
        guard records[id] != nil, records[id]?.segments != segs else { return }
        records[id]?.segments = segs
        save()
    }

    @ObservationIgnored private var rulesSoonTask: Task<Void, Never>?

    /// Runs the sync rules shortly, once: the server adds items in bursts
    /// during a scan and fills in their details over the next moments.
    public func applyRulesSoon(reason: String, delay: Duration = .seconds(60)) {
        guard !rules.isEmpty || !playlistRules.isEmpty else { return }
        rulesSoonTask?.cancel()
        DebugLog.write("[Download] rules check soon: \(reason)")
        rulesSoonTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.applyRules()
        }
    }

    /// When the sync rules last ran against the server, and whether they're running now.
    public private(set) var lastRulesCheck: Date? = UserDefaults.standard.object(forKey: "dl.lastRulesCheck") as? Date
    public private(set) var isCheckingRules = false

    public func applyRules() async {
        Task { await backfillSegments(); await repairEpisodeStills(); await backfillSubtitles(); await checkExistingLengths() }
        guard ProStore.shared.isPro, let client = Session.shared.client, !Connectivity.shared.isOffline else { return }
        if syncOnlyWhenCharging && (!PowerState.isCharging || Connectivity.shared.isExpensive) { return }
        guard !isCheckingRules else { return }
        isCheckingRules = true
        defer {
            isCheckingRules = false
            lastRulesCheck = Date()
            UserDefaults.standard.set(lastRulesCheck, forKey: "dl.lastRulesCheck")
        }
        for rule in rules.values {
            let req = SyncRequest(seriesId: rule.seriesId,
                                  scope: rule.seasonIds.map { .seasons($0) } ?? .series,
                                  unwatchedOnly: rule.unwatchedOnly, limit: rule.limit,
                                  quality: rule.quality, keepSynced: false)
            guard let wanted = try? await resolveEpisodes(req, client: client) else { continue }
            let wantedIds = Set(wanted.map(\.id))
            // Without "new episodes", only "next N" tops itself up as you watch.
            if rule.downloadsNew || rule.limit != nil {
                for e in wanted where records[e.id] == nil { download(e, quality: rule.quality, fromRule: true) }
            }
            if rule.deleteWatched {
                for r in episodes(forSeries: rule.seriesId) where r.fromRule && !wantedIds.contains(r.id) && r.item.isPlayed {
                    delete(r.id)
                }
            }
        }
        for rule in playlistRules.values {
            guard let items = try? await client.playlistItems(rule.playlistId) else { continue }
            let wanted = rule.wanted(from: items)
            // Without "keep in sync", only items already chosen stay topped up
            // (cycling still brings the next ones in for "next N").
            for item in wanted where records[item.id] == nil || records[item.id].map(isFailed) == true {
                if rule.keepSynced || rule.scope == .nextN {
                    download(item, quality: rule.quality, fromRule: true, playlistId: rule.playlistId)
                }
            }
            if rule.removeWatched { cycleOut(rule, wanted: Set(wanted.map(\.id))) }
        }
    }

    // MARK: Control

    public func delete(_ id: String) {
        tasks[id]?.cancel()
        tasks[id] = nil
        if let r = records[id] {
            let fm = FileManager.default
            let dir = folderURL(r)
            if let f = r.fileName { try? fm.removeItem(at: dir.appendingPathComponent(f)) }
            for s in r.subtitles { try? fm.removeItem(at: dir.appendingPathComponent(s.fileName)) }
            for a in r.artwork.values { try? fm.removeItem(at: dir.appendingPathComponent(a)) }
        }
        records[id] = nil
        Self.discardResumeData(at: Self.resumeURL(id))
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
        rules.removeAll(); playlistRules.removeAll()
        containers.removeAll()
        save()
    }

    // MARK: Converted downloads

    /// Play session of each converted download in progress, to keep the
    /// server's conversion going.
    @ObservationIgnored private var conversionSessions: [String: String] = [:]
    @ObservationIgnored private var pingTask: Task<Void, Never>?

    private func startConversionPings() {
        guard pingTask == nil else { return }
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                // Only those still downloading.
                for (id, _) in self.conversionSessions where self.records[id]?.state != .downloading {
                    self.conversionSessions[id] = nil
                }
                if self.conversionSessions.isEmpty { self.pingTask = nil; return }
                guard let client = Session.shared.client else { continue }
                for sid in self.conversionSessions.values { await client.pingTranscode(playSessionId: sid) }
            }
        }
    }

    /// The file's running time, when AVFoundation can read it (MP4, MOV).
    nonisolated static func duration(of url: URL) async -> TimeInterval? {
        let asset = AVURLAsset(url: url)
        guard let d = try? await asset.load(.duration), d.isNumeric, d.seconds > 0 else { return nil }
        return d.seconds
    }

    /// A download much shorter than its title was cut off: retry it.
    private func checkLength(_ id: String, file: URL, runtime: TimeInterval?) async {
        guard let runtime, runtime > 120, let got = await Self.duration(of: file) else { return }
        guard got < runtime * 0.97, runtime - got > 60 else { return }
        DebugLog.write("[Download] \(id) is only \(Int(got / 60)) of \(Int(runtime / 60)) min")
        try? FileManager.default.removeItem(at: file)
        records[id]?.bytesWritten = 0
        records[id]?.progress = 0
        try? FileManager.default.removeItem(at: Self.resumeURL(id))
        fail(id, .truncated(got: got, of: runtime))
        save()
        pump()
    }

    /// Downloads made before the length check: find any that were cut off
    /// (once), mark them failed with the reason so they can be retried.
    public func checkExistingLengths() async {
        let key = "dl.lengthsChecked.v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        for r in records.values where r.isComplete {
            guard let file = localFile(for: r.id), let runtime = r.item.runtime, runtime > 120,
                  let got = await Self.duration(of: file), got < runtime * 0.97, runtime - got > 60 else { continue }
            DebugLog.write("[Download] existing \(r.id) is only \(Int(got / 60)) of \(Int(runtime / 60)) min")
            records[r.id]?.lastError = DownloadFailure.truncated(got: got, of: runtime).message
            records[r.id]?.state = .failed(DownloadFailure.truncated(got: got, of: runtime).message
                                           + " Retry to download it again.")
        }
        save()
    }

    // MARK: Failures and retries

    /// Retries before a download is left failed (temporary problems only).
    public static let maxRetries = 3
    /// Waits before each automatic retry.
    static var retryDelays: [TimeInterval] {
        #if DEBUG
        // Test hook: short waits (`-dl.testRetryDelays YES`).
        if UserDefaults.standard.bool(forKey: "dl.testRetryDelays") { return [2, 3, 4] }
        #endif
        return [30, 120, 600]
    }
    @ObservationIgnored private var retryTimer: Task<Void, Never>?

    /// A failed attempt: temporary problems (server or network) retry on
    /// their own a few times, waiting longer each time; the rest stop with
    /// the reason shown.
    func fail(_ id: String, _ f: DownloadFailure) {
        guard records[id] != nil else { return }
        records[id]?.lastError = f.message
        let used = records[id]?.retryCount ?? 0
        if f.isTemporary && used < Self.maxRetries {
            let delay = Self.retryDelays[min(used, Self.retryDelays.count - 1)]
            records[id]?.retryCount = used + 1
            records[id]?.retryAt = Date().addingTimeInterval(delay)
            records[id]?.state = .queued
            DebugLog.write("[Download] \(id) failed (\(f.message)); retry \(used + 1) of \(Self.maxRetries) in \(Int(delay))s")
            scheduleRetryWake()
        } else {
            records[id]?.retryAt = nil
            records[id]?.state = .failed(f.message)
            DebugLog.write("[Download] \(id) failed: \(f.message)\(f.isTemporary ? " (out of retries)" : "")")
        }
    }

    /// Wakes the queue when the earliest waiting retry is due.
    private func scheduleRetryWake() {
        retryTimer?.cancel()
        guard let next = records.values.compactMap({ $0.state == .queued ? $0.retryAt : nil }).min() else { return }
        retryTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(next.timeIntervalSinceNow, 1)))
            guard !Task.isCancelled, let self else { return }
            self.pump()
            self.scheduleRetryWake()
        }
    }

    /// Retries waiting on an in-app timer never fire once iOS suspends the
    /// app. Start them now on the background session, timed to begin when
    /// the retry is due.
    @ObservationIgnored private var startEarly: Set<String> = []

    func startWaitingRetries() {
        let waiting = records.values.filter { $0.state == .queued && ($0.retryAt ?? .distantPast) > Date() }.map(\.id)
        guard !waiting.isEmpty else { return }
        startEarly.formUnion(waiting)
        DebugLog.write("[Download] \(waiting.count) retries handed to the background session")
        #if os(iOS)
        // A few seconds to ask the server for each file before suspension.
        if backgroundGrace == .invalid {
            backgroundGrace = UIApplication.shared.beginBackgroundTask(withName: "Cinera retries") { [weak self] in
                MainActor.assumeIsolated { self?.endGrace() }
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(20))
                self?.endGrace()
            }
        }
        #endif
        pump()
    }

    /// Waiting for an automatic retry: when, and which attempt.
    public func retryInfo(_ r: DownloadRecord) -> (at: Date, attempt: Int)? {
        guard r.state == .queued, let at = r.retryAt, at > Date() else { return nil }
        return (at, r.retryCount ?? 1)
    }

    /// Signed in (again): start anything that was waiting for the server.
    public func resumeQueue() {
        pump()
        scheduleRetryWake()
    }

    public var failedDownloads: [DownloadRecord] { records.values.filter(isFailed).sorted { $0.addedAt < $1.addedAt } }

    /// Starts every failed download again (fresh automatic retries too).
    public func retryAllFailed() {
        for r in failedDownloads { retry(r.id) }
    }

    public func retry(_ id: String) {
        guard records[id] != nil else { return }
        records[id]?.retryCount = nil
        records[id]?.retryAt = nil
        if records[id]?.state == .paused, tasks[id]?.state == .suspended {
            // Back into the queue; pump continues it when there's a slot.
            records[id]?.state = .queued
            save()
            pump()
            return
        }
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

    /// Every download paused by the user (kept across launches). Queued and
    /// new downloads wait until resumed; transfers keep their progress.
    public private(set) var allPaused: Bool = UserDefaults.standard.bool(forKey: "dl.allPaused")

    public func pauseAll() {
        allPaused = true
        UserDefaults.standard.set(true, forKey: "dl.allPaused")
        suspendRunning(reason: "all paused")
        save()
    }

    public func resumeAll() {
        allPaused = false
        UserDefaults.standard.set(false, forKey: "dl.allPaused")
        DebugLog.write("[Download] resumed all")
        pump()
    }

    /// Suspends running transfers and puts them back in the queue.
    private func suspendRunning(reason: String) {
        for r in records.values where r.state == .downloading || r.state == .preparing {
            tasks[r.id]?.suspend()
            startedAt[r.id] = nil
            records[r.id]?.state = .queued
            DebugLog.write("[Download] \(r.id) suspended (\(reason))")
        }
    }

    public func pause(_ id: String) {
        // Suspend so the transfer keeps its progress (works for converted
        // downloads too, which can't be resumed from saved data).
        tasks[id]?.suspend()
        startedAt[id] = nil
        records[id]?.state = .paused
        save()
        pump()
    }


    // MARK: Temporary files

    /// Removes partial-download files nothing will ever finish:
    /// - normal-session temp files from an earlier launch (those transfers
    ///   ended when the app quit);
    /// - the system's background download folder, when no transfer is left.
    nonisolated static func cleanTemporaryFiles(activeTasks: Int) {
        let fm = FileManager.default
        var freed: Int64 = 0
        func sweep(_ dir: URL) {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return }
            for f in files where f.lastPathComponent.hasPrefix("CFNetworkDownload") {
                freed += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                try? fm.removeItem(at: f)
            }
        }
        sweep(fm.temporaryDirectory)
        if activeTasks == 0 {
            let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            sweep(caches.appendingPathComponent("com.apple.nsurlsessiond/Downloads/\(Bundle.main.bundleIdentifier ?? "")"))
        }
        if freed > 0 { DebugLog.write("[Download] cleared \(freed.byteString) of leftover partial files") }
    }

    /// Deletes the partial file behind saved resume data we won't use.
    nonisolated static func discardResumeData(at url: URL) {
        if let data = try? Data(contentsOf: url),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            let tmp = FileManager.default.temporaryDirectory
            for key in ["NSURLSessionResumeInfoLocalPath", "NSURLSessionResumeInfoTempFileName"] {
                guard let v = plist[key] as? String else { continue }
                let path = v.hasPrefix("/") ? URL(fileURLWithPath: v) : tmp.appendingPathComponent(v)
                try? FileManager.default.removeItem(at: path)
            }
        }
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: Queue

    /// Over the limit (it was lowered): the most recently added running
    /// downloads go back in the queue, keeping what they've downloaded.
    private func enforceLimit() {
        let running = records.values
            .filter { $0.state == .downloading || $0.state == .preparing }
            .sorted { $0.addedAt < $1.addedAt }
        guard running.count > maxConcurrent else { return }
        for r in running.dropFirst(maxConcurrent) {
            // Suspend, don't cancel: the transfer keeps everything received
            // and continues from the same byte. (Converted downloads can't
            // be restarted part-way, so cancelling lost their progress.)
            tasks[r.id]?.suspend()
            startedAt[r.id] = nil
            records[r.id]?.state = .queued
            DebugLog.write("[Download] \(r.id) suspended, back in queue (limit \(maxConcurrent))")
        }
        save()
    }

    private func pump() {
        guard !Connectivity.shared.offlineMode, !allPaused else { return }
        let running = records.values.filter { $0.state == .preparing || $0.state == .downloading }.count
        guard running < maxConcurrent else { return }
        let now = Date()
        let next = records.values.filter { $0.state == .queued && (($0.retryAt ?? .distantPast) <= now || startEarly.contains($0.id)) }
            .sorted { $0.addedAt < $1.addedAt }
        var held: Set<String> = []
        var committed = committedBytes
        var slots = maxConcurrent - running
        for r in next {
            // Resuming a paused-by-limit transfer needs no new space check
            // beyond what it still has to fetch.
            let need = max(r.bytesExpected - max(r.bytesWritten, 0), 0)
            if let limit = storageLimitBytes, committed + need > limit {
                held.insert(r.id)
                continue
            }
            guard slots > 0 else { continue }
            slots -= 1
            committed += need
            records[r.id]?.state = .preparing
            Task { await start(r.id) }
        }
        if held != heldForSpace {
            heldForSpace = held
            if !held.isEmpty { DebugLog.write("[Download] \(held.count) waiting: storage limit \(storageLimitGB) GB reached") }
        }
    }

    private func start(_ id: String) async {
        guard let record = records[id], let client = Session.shared.client else {
            records[id]?.state = .queued
            return
        }
        // A transfer suspended by the limit or Pause: just carry on.
        if let task = tasks[id], task.state == .suspended {
            task.resume()
            startedAt[id] = Date()
            records[id]?.state = .downloading
            DebugLog.write("[Download] continue \(id)")
            startWatchdog()
            save()
            return
        }
        // Picks up where it stopped (older pauses saved resume data).
        let resume = Self.resumeURL(id)
        if let data = try? Data(contentsOf: resume) {
            try? FileManager.default.removeItem(at: resume)
            let task = session.downloadTask(withResumeData: data)
            task.taskDescription = id
            tasks[id] = task
            startedAt[id] = Date()
            records[id]?.state = .downloading
            task.resume()
            DebugLog.write("[Download] resume \(id)")
            startWatchdog()
            save()
            return
        }
        do {
            let (url, ext, expected) = try await resolveSource(record, client: client)
            // Paused, deleted, failed or rescheduled while the server was
            // being asked: an older start mustn't override that.
            guard records[id]?.state == .preparing, tasks[id] == nil else {
                DebugLog.write("[Download] \(id) start abandoned (state \(String(describing: records[id]?.state)), task \(tasks[id] != nil))")
                return
            }
            var req = URLRequest(url: url)
            req.setValue(client.authHeader, forHTTPHeaderField: "Authorization")
            req.allowsCellularAccess = allowCellular
            let foreground = usingForeground.contains(id)
            let task = (foreground ? foregroundSession : session).downloadTask(with: req)
            task.taskDescription = id
            if startEarly.remove(id) != nil, !foreground, let at = records[id]?.retryAt, at > Date() {
                task.earliestBeginDate = at
            }
            tasks[id] = task
            startedAt[id] = Date()
            DebugLog.write("[Download] start \(id) \(ext) quality=\(record.quality.rawValue) \(foreground ? "foreground" : "background")")
            startWatchdog()
            records[id]?.fileName = "\(id).\(ext)"
            records[id]?.bytesExpected = expected
            records[id]?.isConverted = url != client.originalDownloadURL(itemId: id)
            records[id]?.state = .downloading
            task.resume()
            save()
            await fetchExtras(id: id, client: client)
        } catch {
            let failure: DownloadFailure
            if case JellyfinError.http(let code)? = error as? JellyfinError { failure = .http(code) }
            else if case JellyfinError.unauthorized? = error as? JellyfinError { failure = .http(401) }
            else if let j = error as? JellyfinError { failure = .other(j.localizedDescription) }
            else { failure = .from(error as NSError) }
            fail(id, failure)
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
        // A converted download carries one audio track: make it the
        // preferred language when the title has it. (Originals keep all.)
        let lang = PlaybackSettings.shared.preferredAudioLanguage
        if !lang.isEmpty, let match = r.item.mediaSources?.first?.audioStreams.first(where: { Languages.same($0.language, lang) }) {
            req.audioStreamIndex = match.index
        }
        var info = try await client.playbackInfo(r.item.id, req)
        // Didn't know the tracks before asking: ask again for the preferred one.
        if req.audioStreamIndex == nil, !lang.isEmpty, let first = info.mediaSources.first, first.supportsDirectPlay != true,
           let match = first.audioStreams.first(where: { Languages.same($0.language, lang) }),
           match.index != first.defaultAudioStreamIndex {
            req.audioStreamIndex = match.index
            info = try await client.playbackInfo(r.item.id, req)
        }
        guard let source = info.mediaSources.first else { throw JellyfinError.message("No media found.") }
        records[r.id]?.item.mediaSources = [source]

        if source.supportsDirectPlay == true, let url = client.originalDownloadURL(itemId: r.item.id) {
            let ext = (source.container ?? "mp4").split(separator: ",").first.map(String.init) ?? "mp4"
            return (url, ext, source.size ?? r.quality.estimatedSize(for: r.item))
        }
        guard let t = source.transcodingUrl, let url = client.absolute(t) else {
            throw JellyfinError.message("The server can't convert this file.")
        }
        if let sid = info.playSessionId { conversionSessions[r.id] = sid; startConversionPings() }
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
            try? data.write(to: folderURL(r).appendingPathComponent(name))
            subs.append(LocalSubtitle(streamIndex: s.index, label: s.label, language: s.language,
                                      isForced: s.isForced ?? false, fileName: name))
        }
        records[id]?.subtitles = subs
        // Await first, then write: writing into `records` across an await
        // would put back a stale copy (e.g. undo a retry being scheduled).
        let segs = (try? await client.mediaSegments(id)) ?? []
        records[id]?.segments = segs

        var art: [String: String] = [:]
        for type in [ImageType.primary, .backdrop, .logo, .thumb] {
            if let name = await saveImage(Self.artworkSource(r.item, type, client: client), name: "\(id).\(type.rawValue).jpg", in: folderURL(r)) {
                if type == .primary { await ImageLoader.shared.forget(folderURL(r).appendingPathComponent(name)) }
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
            var art: [String: String] = containerArtwork[item.id] ?? [:]
            for type in [ImageType.primary, .backdrop, .logo, .thumb, .banner] {
                if let name = await saveImage(item.imageURL(type, width: type == .backdrop ? 1920 : 800), name: "\(item.id).\(type.rawValue).jpg", in: Self.appDirectory) {
                    art[type.rawValue] = name
                }
            }
            containerArtwork[item.id] = art
        }
    }

    private func saveImage(_ url: URL?, name: String, in dir: URL) async -> String? {
        guard let url, !url.isFileURL, let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              (resp.mimeType ?? "image").hasPrefix("image") else { return nil }
        try? data.write(to: dir.appendingPathComponent(name))
        return name
    }

    #if os(iOS)
    @ObservationIgnored private var backgroundGrace: UIBackgroundTaskIdentifier = .invalid

    /// The app is leaving the screen. Transfers on the background session
    /// carry on by themselves. Ones that fell back to the normal session
    /// (stuck at zero bytes earlier) are moved over to it so they keep going
    /// too; any that can't be resumed (live conversions) get the extra time
    /// iOS allows and pick up again when the app comes back.
    public func appWillLeaveForeground() {
        let active = usingForeground.filter { tasks[$0] != nil }
        guard !active.isEmpty else { startWaitingRetries(); return }
        // Only move transfers the server can resume part-way (byte ranges);
        // live conversions keep running for as long as iOS allows instead of
        // starting over.
        let moving = active.filter { id in
            let r = tasks[id]?.response as? HTTPURLResponse
            return (r?.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased() == "bytes"
        }
        // Live conversions can't resume part-way, and a normal transfer dies
        // once iOS suspends the app ("server stopped responding" on return).
        // Start them again on the background session, which keeps going.
        for id in active.subtracting(moving) {
            guard let old = tasks[id], let req = old.originalRequest else { continue }
            old.cancel()
            let t = session.downloadTask(with: req)
            t.taskDescription = id
            tasks[id] = t
            startedAt[id] = Date()
            usingForeground.remove(id)
            records[id]?.bytesWritten = 0
            records[id]?.progress = 0
            t.resume()
            DebugLog.write("[Download] \(id) live conversion restarted on background session")
        }
        startWaitingRetries()
        save()
        if backgroundGrace == .invalid {
            backgroundGrace = UIApplication.shared.beginBackgroundTask(withName: "Cinera downloads") { [weak self] in
                MainActor.assumeIsolated { self?.endGrace() }
            }
        }
        for id in moving {
            guard let task = tasks[id] else { continue }
            task.cancel { [weak self] data in
                Task { @MainActor in
                    guard let self, self.records[id] != nil else { return }
                    self.tasks[id] = nil
                    self.usingForeground.remove(id)
                    if let data {
                        let t = self.session.downloadTask(withResumeData: data)
                        t.taskDescription = id
                        self.tasks[id] = t
                        self.startedAt[id] = Date()
                        t.resume()
                        DebugLog.write("[Download] \(id) moved to background session")
                    } else {
                        // No resume data after all: queue it again.
                        self.records[id]?.state = .queued
                        DebugLog.write("[Download] \(id) no resume data, requeued")
                        self.pump()
                    }
                    self.save()
                    if self.usingForeground.filter({ self.tasks[$0] != nil }).isEmpty { self.endGrace() }
                }
            }
        }
    }

    private func endGrace() {
        guard backgroundGrace != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundGrace)
        backgroundGrace = .invalid
    }
    #endif

    /// Restarts transfers that are stuck at zero bytes on the normal
    /// (foreground) session, and logs why.
    private func startWatchdog() {
        guard watchdog == nil else { return }
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self else { return }
                // Conversions can take a few minutes to send their first byte;
                // the background session gets there on its own, and a normal
                // transfer only helps while the app stays on screen.
                #if os(iOS)
                let onScreen = UIApplication.shared.applicationState == .active
                #else
                let onScreen = true
                #endif
                let stuck = !onScreen ? [] : self.records.values.filter { r in
                    r.state == .downloading && r.bytesWritten == 0 && !self.usingForeground.contains(r.id)
                        && self.tasks[r.id]?.state == .running
                        && (self.startedAt[r.id].map { Date().timeIntervalSince($0) > 180 } ?? false)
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
        // Converted downloads: the server reports the original's size, not
        // the smaller file being made, so keep the estimate for the chosen
        // quality (raised if the real file turns out bigger).
        let converted = records[id]!.isConverted ?? (records[id]!.quality != .original)
        var total = expected > 0 && !converted ? expected : records[id]!.bytesExpected
        if converted && written > total { total = Int64(Double(written) * 1.05) }
        records[id]?.waitingForNetwork = false
        records[id]?.bytesWritten = written
        records[id]?.bytesExpected = total
        records[id]?.progress = total > 0 ? min(Double(written) / Double(total), 0.99) : 0
        sampleSpeed()
    }

    fileprivate func finished(id: String, staged: URL?, status: Int, error: String?, failure: DownloadFailure? = nil) {
        tasks[id] = nil
        startedAt[id] = nil
        usingForeground.remove(id)
        DebugLog.write("[Download] finished \(id) status=\(status) error=\(error ?? "-")")
        guard records[id] != nil else {
            if let staged { try? FileManager.default.removeItem(at: staged) }
            return
        }
        if let staged, (200..<300).contains(status), let name = records[id]?.fileName, let rec = records[id] {
            let dest = folderURL(rec).appendingPathComponent(name)
            try? FileManager.default.removeItem(at: dest)
            do {
                try FileManager.default.moveItem(at: staged, to: dest)
                let size = (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                records[id]?.bytesWritten = size
                records[id]?.bytesExpected = size
                records[id]?.progress = 1
                records[id]?.state = .completed
                conversionSessions[id] = nil
                // A conversion the server stopped early still ends "successfully":
                // check the file is the whole title.
                let runtime = rec.item.runtime
                Task { await self.checkLength(id, file: dest, runtime: runtime) }
            } catch {
                fail(id, DownloadFailure.from(error as NSError))
            }
        } else if let staged {
            try? FileManager.default.removeItem(at: staged)
            fail(id, DownloadFailure.http(status))
        } else if records[id]?.state != .paused && records[id]?.state != .queued {
            fail(id, failure ?? .other(error ?? "Download failed"))
        }
        save()
        pump()
        // Nothing left in flight: sweep any partial files left behind.
        if tasks.isEmpty { Task.detached { Self.cleanTemporaryFiles(activeTasks: 0) } }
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
        let ns = error as NSError
        if ns.code == NSURLErrorCancelled { return }
        // Keep what's downloaded so a retry carries on from there.
        if let data = ns.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            try? data.write(to: DownloadManager.resumeURL(id))
        }
        let failure = DownloadFailure.from(ns)
        Task { @MainActor in
            DownloadManager.shared.finished(id: id, staged: nil, status: 0, error: failure.message, failure: failure)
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

    /// A newer choice (marked watched/unwatched) replaces anything saved
    /// offline, so a later sync can't undo it.
    public func forget(_ itemId: String) {
        guard pending.removeValue(forKey: itemId) != nil else { return }
        persist()
    }

    public func record(itemId: String, position: TimeInterval, played: Bool, date: Date = Date()) {
        // Keep the newest if this title is already waiting.
        if let existing = pending[itemId], existing.date > date { return }
        pending[itemId] = Entry(position: position, played: played, date: date)
        persist()
    }

    public func flush() async {
        guard !pending.isEmpty, let client = await Session.shared.client else { return }
        for (id, e) in pending {
            do {
                // The most recent wins: if the server changed after this
                // (watched elsewhere), keep the server's and update here.
                if let server = try? await client.item(id).userData, let serverDate = server.lastPlayedDate,
                   serverDate > e.date.addingTimeInterval(1) {
                    pending[id] = nil
                    let position = TimeInterval(server.playbackPositionTicks ?? 0) / 10_000_000
                    let played = server.played ?? false
                    await MainActor.run {
                        DownloadManager.shared.applyWatch(id, position: position, played: played, at: serverDate)
                        WatchLedger.shared.note(id, position: position, played: played, at: serverDate)
                    }
                    DebugLog.write("[Offline] kept server's newer state for \(id)")
                    continue
                }
                try await client.updatePosition(id, ticks: e.played ? 0 : e.position.ticks, played: e.played, at: e.date)
                pending[id] = nil
                DebugLog.write("[Offline] synced \(id) played=\(e.played) position=\(Int(e.position))s")
            } catch {
                DebugLog.write("[Offline] sync failed for \(id): \(error.localizedDescription)")
                break
            }
        }
        persist()
        await MainActor.run { LibraryStore.shared.invalidateHome() }
    }

    private func persist() {
        try? JSONEncoder().encode(pending).write(to: url, options: .atomic)
    }
}

/// Why a download failed, in plain words, and whether trying again could help.
enum DownloadFailure {
    case http(Int)
    case network(Int)
    case noSpace
    /// The server stopped converting partway (the file is too short).
    case truncated(got: TimeInterval, of: TimeInterval)
    case other(String)

    static func from(_ e: NSError) -> DownloadFailure {
        if e.domain == NSCocoaErrorDomain && (e.code == NSFileWriteOutOfSpaceError) { return .noSpace }
        if e.domain == NSPOSIXErrorDomain && e.code == 28 { return .noSpace }   // ENOSPC
        if e.domain == NSURLErrorDomain {
            if e.code == NSURLErrorCannotWriteToFile || e.code == NSURLErrorCannotCreateFile { return .noSpace }
            return .network(e.code)
        }
        return .other(e.localizedDescription)
    }

    /// Server hiccups and dropped connections can work next time; being
    /// refused, a missing file or a full disk can't.
    var isTemporary: Bool {
        switch self {
        case .http(let s): return s >= 500 || s == 408 || s == 429
        case .network(let c):
            return ![NSURLErrorUserAuthenticationRequired, NSURLErrorNoPermissionsToReadFile,
                     NSURLErrorFileDoesNotExist, NSURLErrorBadURL, NSURLErrorUnsupportedURL].contains(c)
        case .truncated: return true
        case .noSpace, .other: return false
        }
    }

    var message: String {
        switch self {
        case .http(401): return "Your sign-in has expired. Sign in again, then retry."
        case .http(403): return "Your Jellyfin account isn't allowed to download."
        case .http(404): return "The file isn't on your server any more."
        case .http(429): return "Your server is busy. Too many requests."
        case .http(let s) where s >= 500: return "Your server had a problem (error \(s))."
        case .http(let s): return "Your server refused the download (error \(s))."
        case .noSpace: return "Not enough free space on this device."
        case .truncated(let got, let total):
            return "Only \(Int(got / 60)) of \(Int(total / 60)) minutes downloaded: the server stopped converting partway."
        case .network(let c):
            switch c {
            case NSURLErrorNotConnectedToInternet: return "No internet connection."
            case NSURLErrorNetworkConnectionLost: return "The connection dropped."
            case NSURLErrorTimedOut: return "Your server stopped responding."
            case NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
                return "Couldn't reach your server."
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot:
                return "A secure connection to your server couldn't be made."
            case NSURLErrorInternationalRoamingOff, NSURLErrorDataNotAllowed: return "Mobile data isn't allowed for downloads."
            default: return "The download was interrupted (network error \(c))."
            }
        case .other(let m): return m
        }
    }
}
