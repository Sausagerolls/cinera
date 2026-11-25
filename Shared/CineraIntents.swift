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

enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case notSignedIn, nothing
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notSignedIn: return "Sign in to your Jellyfin server in Cinera first."
        case .nothing: return "There's nothing to continue."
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
    }
}
