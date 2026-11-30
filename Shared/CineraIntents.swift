import AppIntents
import CineraCore

/// A film, show or episode for Shortcuts and Siri.
struct TitleEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Title"
    static let defaultQuery = TitleQuery()

    let id: String
    let name: String
    let subtitle: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(subtitle)")
    }

    init(_ item: BaseItem) {
        id = item.id
        name = Fmt.title(item)
        subtitle = (item.isEpisode ? item.episodeCode : Fmt.years(item)) ?? ""
    }
}

struct TitleQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [TitleEntity] {
        guard let client = Session.shared.client else {
            return identifiers.compactMap { DownloadManager.shared.record(for: $0)?.item }.map(TitleEntity.init)
        }
        var q = JellyfinClient.ItemQuery()
        q.ids = identifiers
        return try await client.items(q).items.map(TitleEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [TitleEntity] {
        guard let client = Session.shared.client else { return [] }
        return try await client.search(string, limit: 20).map(TitleEntity.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [TitleEntity] {
        let lib = LibraryStore.shared
        if lib.homeLoadedAt == nil { await lib.loadHome() }
        return (lib.continueWatching + lib.nextUp + Watchlist.shared.items).prefix(15).map(TitleEntity.init)
    }
}

struct PlayTitleIntent: AppIntent {
    static let title: LocalizedStringResource = "Play Title"
    static let description = IntentDescription("Plays a film or episode in Cinera.")
    static let openAppWhenRun = true

    @Parameter(title: "Title") var title: TitleEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        await DeepLink.shared.play(id: title.id)
        return .result()
    }
}

struct OpenTitleIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Title"
    static let description = IntentDescription("Shows a film or show in Cinera.")
    static let openAppWhenRun = true

    @Parameter(title: "Title") var title: TitleEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        await DeepLink.shared.open(id: title.id)
        return .result()
    }
}

struct ContinueWatchingIntent: AppIntent {
    static let title: LocalizedStringResource = "Continue Watching"
    static let description = IntentDescription("Resumes whatever you were last watching.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let client = Session.shared.client else { throw IntentError.notSignedIn }
        let resume = try await client.resume(limit: 1)
        let next = resume.isEmpty ? try await client.nextUp(limit: 1) : resume
        guard let item = next.first else { throw IntentError.nothing }
        DeepLink.shared.play(item)
        return .result()
    }
}

struct WatchNextEpisodeIntent: AppIntent {
    static let title: LocalizedStringResource = "Play Next Episode"
    static let description = IntentDescription("Plays the next episode of a show.")
    static let openAppWhenRun = true

    @Parameter(title: "Show") var show: TitleEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let client = Session.shared.client else { throw IntentError.notSignedIn }
        guard let ep = try await client.nextUp(seriesId: show.id, limit: 1).first else { throw IntentError.nothing }
        DeepLink.shared.play(ep)
        return .result()
    }
}

struct DownloadNextEpisodesIntent: AppIntent {
    static let title: LocalizedStringResource = "Download Next Episodes"
    static let description = IntentDescription("Downloads the next unwatched episodes of a show for watching offline.")

    @Parameter(title: "Show") var show: TitleEntity
    @Parameter(title: "Number of Episodes", default: 3, inclusiveRange: (1, 30)) var count: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Download the next \(\.$count) episodes of \(\.$show)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard Session.shared.client != nil, !Connectivity.shared.isOffline else { throw IntentError.notSignedIn }
        let dl = DownloadManager.shared
        let request = SyncRequest(seriesId: show.id, scope: .series, unwatchedOnly: true, limit: count, quality: dl.defaultQuality)
        let queued = try await dl.sync(request)
        if queued == 0 { return .result(dialog: "You've watched every episode of \(show.name).") }
        return .result(dialog: "Downloading \(queued) episode\(queued == 1 ? "" : "s") of \(show.name).")
    }
}

struct MarkWatchedIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark as Watched"
    static let description = IntentDescription("Marks a film, show or episode as watched or unwatched.")

    @Parameter(title: "Title") var title: TitleEntity
    @Parameter(title: "Watched", default: true) var watched: Bool

    static var parameterSummary: some ParameterSummary {
        When(\.$watched, .equalTo, true) {
            Summary("Mark \(\.$title) as watched") { \.$watched }
        } otherwise: {
            Summary("Mark \(\.$title) as unwatched") { \.$watched }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let client = Session.shared.client else { throw IntentError.notSignedIn }
        let item = try await client.item(title.id)
        guard await LibraryStore.shared.setPlayed(item, watched) else { throw IntentError.failed }
        return .result(dialog: "Marked \(title.name) as \(watched ? "watched" : "unwatched").")
    }
}

struct PauseDownloadsIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause Downloads"
    static let description = IntentDescription("Pauses or resumes all of Cinera's downloads.")

    @Parameter(title: "Paused", default: true) var paused: Bool

    static var parameterSummary: some ParameterSummary {
        When(\.$paused, .equalTo, true) {
            Summary("Pause all downloads") { \.$paused }
        } otherwise: {
            Summary("Resume all downloads") { \.$paused }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let dl = DownloadManager.shared
        if paused { dl.pauseAll() } else { dl.resumeAll() }
        return .result(dialog: paused ? "Downloads paused." : "Downloads resumed.")
    }
}

struct SyncDownloadsIntent: AppIntent {
    static let title: LocalizedStringResource = "Sync Downloads"
    static let description = IntentDescription("Runs Smart Sync now: downloads new episodes for the shows you keep in sync and removes watched ones.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard ProStore.shared.isPro else { throw IntentError.needsPro }
        guard Session.shared.client != nil, !Connectivity.shared.isOffline else { throw IntentError.notSignedIn }
        let before = DownloadManager.shared.activeDownloads.count
        await DownloadManager.shared.applyRules()
        let added = max(0, DownloadManager.shared.activeDownloads.count - before)
        return .result(dialog: added == 0 ? "Everything's up to date." : "Downloading \(added) new episode\(added == 1 ? "" : "s").")
    }
}

enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case notSignedIn, nothing, failed, needsPro
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notSignedIn: return "Cinera needs to be connected to your Jellyfin server."
        case .nothing: return "There's nothing to continue."
        case .failed: return "Your Jellyfin server didn't accept the change."
        case .needsPro: return "Smart Sync is part of Cinera Pro."
        }
    }
}

struct CineraShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ContinueWatchingIntent(),
                    phrases: ["Continue watching in \(.applicationName)", "Resume \(.applicationName)"],
                    shortTitle: "Continue Watching", systemImageName: "play.circle")
        AppShortcut(intent: PlayTitleIntent(),
                    phrases: ["Play \(\.$title) in \(.applicationName)", "Watch \(\.$title) in \(.applicationName)"],
                    shortTitle: "Play Title", systemImageName: "play.rectangle")
        AppShortcut(intent: OpenTitleIntent(),
                    phrases: ["Show \(\.$title) in \(.applicationName)"],
                    shortTitle: "Open Title", systemImageName: "film")
        AppShortcut(intent: WatchNextEpisodeIntent(),
                    phrases: ["Play the next episode of \(\.$show) in \(.applicationName)",
                              "Watch the next episode of \(\.$show) in \(.applicationName)"],
                    shortTitle: "Next Episode", systemImageName: "forward.end")
        AppShortcut(intent: DownloadNextEpisodesIntent(),
                    phrases: ["Download \(\.$show) in \(.applicationName)",
                              "Download the next episodes of \(\.$show) in \(.applicationName)"],
                    shortTitle: "Download Episodes", systemImageName: "arrow.down.circle")
        AppShortcut(intent: MarkWatchedIntent(),
                    phrases: ["Mark \(\.$title) as watched in \(.applicationName)"],
                    shortTitle: "Mark as Watched", systemImageName: "checkmark.circle")
        AppShortcut(intent: SyncDownloadsIntent(),
                    phrases: ["Sync my downloads in \(.applicationName)", "Sync \(.applicationName)"],
                    shortTitle: "Sync Downloads", systemImageName: "arrow.triangle.2.circlepath")
        AppShortcut(intent: PauseDownloadsIntent(),
                    phrases: ["Pause downloads in \(.applicationName)"],
                    shortTitle: "Pause Downloads", systemImageName: "pause.circle")
    }
}
