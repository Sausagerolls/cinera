import SwiftUI
import CineraCore

struct MacItemDetail: View {
    let item: BaseItem
    var body: some View {
        switch item.type {
        case .series: MacSeriesDetail(seed: item)
        case .person: MacPersonDetail(person: item)
        case .boxSet: MacCollectionDetail(seed: item)
        case .season:
            if let sid = item.seriesId {
                MacSeriesDetail(seed: BaseItem(id: sid, name: item.seriesName, type: .series), initialSeason: item.id)
            } else { MacTitleDetail(seed: item) }
        default: MacTitleDetail(seed: item)
        }
    }
}

// MARK: - Shared pieces

/// Wide backdrop header with title block bottom-left.
struct MacDetailHeader<Info: View, Actions: View>: View {
    let item: BaseItem
    @ViewBuilder var info: Info
    @ViewBuilder var actions: Actions

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ArtworkImage(item.imageURL(.backdrop, width: 2400), maxPixel: 2600)
                .frame(height: 540)
                .frame(maxWidth: .infinity)
                .clipped()
            LinearGradient(stops: [.init(color: .clear, location: 0.25), .init(color: Color.cineraBase, location: 1)],
                           startPoint: .top, endPoint: .bottom)
            LinearGradient(colors: [Color.cineraBase.opacity(0.9), .clear], startPoint: .leading, endPoint: .center)
            VStack(alignment: .leading, spacing: 14) {
                info
                actions
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.bottom, 28)
        }
        .frame(height: 540)
    }
}

struct MacRoundButton: View {
    let icon: String
    let help: String
    var active = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(active ? Color.cineraAccent : .white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 40, height: 40)
                .cineraGlass(in: Circle(), interactive: true)
        }
        .buttonStyle(PressScaleStyle())
        .help(help)
    }
}

struct MacPlayButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "play.fill")
                .font(.headline)
                .foregroundStyle(Color.onCineraAccent)
                .padding(.horizontal, 26)
                .frame(height: 40)
                .background(Color.cineraAccent, in: Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .keyboardShortcut(.return, modifiers: [])
    }
}

struct MacDownloadButton: View {
    let item: BaseItem
    var body: some View {
        let dl = DownloadManager.shared
        let r = dl.record(for: item.id)
        Menu {
            switch r?.state {
            case nil:
                ForEach(DownloadQuality.allCases) { q in
                    Button("\(q.label) · ~\(q.estimatedSize(for: item).byteString)") { dl.download(item, quality: q) }
                }
            case .completed: Button("Remove Download", role: .destructive) { dl.delete(item.id) }
            case .failed, .paused:
                Button("Retry") { dl.retry(item.id) }
                Button("Cancel", role: .destructive) { dl.delete(item.id) }
            default:
                Button("Pause") { dl.pause(item.id) }
                Button("Cancel Download", role: .destructive) { dl.delete(item.id) }
            }
        } label: {
            ZStack {
                switch r?.state {
                case .downloading, .preparing: ProgressRing(progress: r?.progress ?? 0)
                case .completed: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.cineraAccent)
                case .queued: Image(systemName: "clock")
                case .failed: Image(systemName: "exclamationmark.circle").foregroundStyle(.red)
                case .paused: Image(systemName: "pause.circle")
                case nil: Image(systemName: "arrow.down")
                }
            }
            .font(.system(size: 15, weight: .semibold))
            .frame(width: 40, height: 40)
            .cineraGlass(in: Circle(), interactive: true)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Download")
        .disabled(Connectivity.shared.isOffline && r == nil)
    }
}

struct MacInfoColumn: View {
    let item: BaseItem
    var body: some View {
        let people = item.people ?? []
        let rows: [(String, String)] = [
            ("Directed by", people.filter { $0.type == "Director" }.compactMap(\.name).joined(separator: ", ")),
            ("Written by", people.filter { $0.type == "Writer" }.compactMap(\.name).prefix(3).joined(separator: ", ")),
            ("Studio", (item.studios ?? []).compactMap(\.name).prefix(2).joined(separator: ", ")),
            ("Genres", (item.genres ?? []).joined(separator: ", ")),
            ("Released", Fmt.airDate(item.premiereDate) ?? ""),
        ].filter { !$0.1.isEmpty }
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            ForEach(rows, id: \.0) { r in
                GridRow {
                    Text(r.0).foregroundStyle(.secondary)
                    Text(r.1)
                }
                .font(.callout)
            }
        }
    }
}

struct MacCastRail: View {
    let people: [Person]
    var body: some View {
        let cast = Array(people.filter { $0.type == "Actor" }.prefix(24))
        if !cast.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Cast").sectionTitleStyle().padding(.horizontal, 40)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(cast) { p in
                            NavigationLink(value: BaseItem(person: p)) {
                            VStack(spacing: 6) {
                                ArtworkImage(Session.shared.client?.personImageURL(p), placeholderIcon: "person.fill", maxPixel: 300)
                                    .frame(width: 96, height: 96).clipShape(Circle())
                                    .overlay(Circle().stroke(Color.cineraStroke))
                                Text(p.name ?? "").font(.callout.weight(.semibold)).lineLimit(1)
                                Text(p.role ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(width: 110)
                            }
                            .buttonStyle(.plain)
                            .hoverLift()
                        }
                    }
                    .padding(.horizontal, 40)
                }
            }
        }
    }
}

// MARK: - Film / episode

struct MacTitleDetail: View {
    @State private var item: BaseItem
    @State private var similar: [BaseItem] = []
    @Environment(\.play) private var play

    init(seed: BaseItem) { _item = State(initialValue: seed) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                MacDetailHeader(item: item) {
                    if item.isEpisode {
                        NavigationLink(value: BaseItem(id: item.seriesId ?? "", name: item.seriesName, type: .series)) {
                            Text((item.seriesName ?? "") + "  ›").font(.title3.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                        }
                        .buttonStyle(.plain)
                        Text(item.displayName).font(.system(size: 36, weight: .bold, design: .serif))
                        Text([item.episodeCode, Fmt.airDate(item.premiereDate), Fmt.runtime(item.runtime)].compactMap { $0 }.joined(separator: "  ·  "))
                            .foregroundStyle(.secondary)
                    } else {
                        TitleLogo(item: item, maxWidth: 460, maxHeight: 140, alignment: .leading)
                        HStack(spacing: 10) {
                            Text(Fmt.metaLine(item)).foregroundStyle(.secondary)
                            if let r = item.communityRating {
                                Label(String(format: "%.1f", r), systemImage: "star.fill").foregroundStyle(Color.cineraAccent)
                            }
                        }
                        .font(.callout.weight(.medium))
                    }
                    if !item.qualityBadges.isEmpty {
                        HStack(spacing: 6) { ForEach(item.qualityBadges, id: \.self) { QualityBadge($0) } }
                    }
                } actions: {
                    HStack(spacing: 12) {
                        MacPlayButton(title: item.progress != nil ? "Resume" : "Play") { play(item) }
                        if item.progress != nil {
                            MacRoundButton(icon: "arrow.counterclockwise", help: "Play from Beginning") { play(item, from: 0) }
                        }
                        MacDownloadButton(item: item)
                        if !item.isEpisode { MacWatchlistButton(item: item) }
                        MacRoundButton(icon: item.isPlayed ? "checkmark.circle.fill" : "checkmark.circle",
                                       help: item.isPlayed ? "Mark Unwatched" : "Mark Watched", active: item.isPlayed) {
                            Task { if await LibraryStore.shared.setPlayed(item, !item.isPlayed) { await load() } }
                        }
                        MacRoundButton(icon: item.isFavorite ? "heart.fill" : "heart", help: "Favourite", active: item.isFavorite) {
                            Task { if await LibraryStore.shared.toggleFavourite(item) != nil { await load() } }
                        }
                        if let rem = Fmt.remaining(item) {
                            Text(rem).font(.callout).foregroundStyle(.secondary).padding(.leading, 6)
                        }
                    }
                }

                HStack(alignment: .top, spacing: 50) {
                    if let o = item.overview {
                        Text(o).font(.body).foregroundStyle(.secondary).lineSpacing(3).frame(maxWidth: 640, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    MacInfoColumn(item: item)
                }
                .padding(.horizontal, 40)

                MacExtras(item: item)
                MacCastRail(people: item.people ?? [])
                MacRail(title: "More Like This", items: similar, style: .poster)
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbarScrim()
        .navigationTitle(item.isEpisode ? (item.seriesName ?? "") : item.displayName)
        .task(id: item.id) { await load() }
        .onChange(of: LibraryStore.shared.userDataRevision) { _, _ in Task { await load() } }
    }

    private func load() async {
        guard let client = Session.shared.client, !Connectivity.shared.isOffline else {
            if let r = DownloadManager.shared.record(for: item.id) { item = r.item }
            return
        }
        if let full = try? await client.item(item.id) { item = full }
        if similar.isEmpty, !item.isEpisode { similar = (try? await client.similar(item.id)) ?? [] }
    }
}

// MARK: - Series

struct MacSeriesDetail: View {
    @State private var series: BaseItem
    @State private var seasons: [BaseItem] = []
    @State private var season: String?
    @State private var episodes: [BaseItem] = []
    @State private var nextUp: BaseItem?
    @State private var similar: [BaseItem] = []
    @State private var sync: SyncSheetSeed?
    @State private var showPreset = false
    @State private var paywall = false
    @Environment(\.play) private var play

    init(seed: BaseItem, initialSeason: String? = nil) {
        _series = State(initialValue: seed)
        _season = State(initialValue: initialSeason)
    }

    private var offline: Bool { Connectivity.shared.isOffline }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                MacDetailHeader(item: series) {
                    TitleLogo(item: series, maxWidth: 460, maxHeight: 140, alignment: .leading)
                    Text(Fmt.metaLine(series)).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    if let o = series.overview {
                        Text(o).foregroundStyle(.white.opacity(0.75)).lineLimit(4)
                    }
                } actions: {
                    HStack(spacing: 12) {
                        if let next = nextUp ?? episodes.first(where: { !$0.isPlayed }) ?? episodes.first {
                            MacPlayButton(title: (next.progress != nil ? "Resume " : "Play ") + (next.episodeCode?.replacingOccurrences(of: " · ", with: "") ?? "")) {
                                play(next)
                            }
                        }
                        MacRoundButton(icon: DownloadManager.shared.rules[series.id] != nil ? "arrow.triangle.2.circlepath" : "arrow.down",
                                       help: "Download Options", active: DownloadManager.shared.rules[series.id] != nil) {
                            sync = SyncSheetSeed(seasons: [])
                        }
                        .disabled(offline)
                        MacWatchlistButton(item: series)
                        MacRoundButton(icon: series.isPlayed ? "checkmark.circle.fill" : "checkmark.circle",
                                       help: "Mark Show Watched", active: series.isPlayed) {
                            Task { if await LibraryStore.shared.setPlayed(series, !series.isPlayed) { await load() } }
                        }
                        .disabled(offline)
                        MacRoundButton(icon: series.isFavorite ? "heart.fill" : "heart", help: "Favourite", active: series.isFavorite) {
                            Task { if await LibraryStore.shared.toggleFavourite(series) != nil { await load() } }
                        }
                        .disabled(offline)
                        MacRoundButton(icon: "slider.horizontal.3", help: "Playback Preferences for This Show",
                                       active: ShowPresets.shared.preset(for: series.id) != nil) {
                            if ProStore.shared.isPro { showPreset = true } else { paywall = true }
                        }
                        let n = DownloadManager.shared.downloadedCount(forSeries: series.id)
                        if n > 0 { Text("\(n) downloaded").font(.callout).foregroundStyle(.secondary) }
                    }
                }

                if seasons.count > 0 {
                    HStack {
                        Picker("Season", selection: $season) {
                            ForEach(seasons) { Text($0.displayName).tag(String?.some($0.id)) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        Spacer()
                        if let sid = season, !offline {
                            Button { sync = SyncSheetSeed(seasons: [sid]) } label: { Label("Download Season", systemImage: "arrow.down.circle") }
                        }
                    }
                    .padding(.horizontal, 40)
                }

                MacExtras(item: series)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 22, alignment: .top)], spacing: 26) {
                    ForEach(episodes) { e in MacEpisodeCard(episode: e) }
                }
                .padding(.horizontal, 40)
                .animation(.easeInOut(duration: 0.2), value: episodes.map(\.id))

                MacCastRail(people: series.people ?? [])
                MacRail(title: "More Like This", items: similar, style: .poster)
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbarScrim()
        .navigationTitle(series.displayName)
        .task(id: series.id) { await load() }
        .onChange(of: season) { _, _ in Task { await loadEpisodes() } }
        .onChange(of: LibraryStore.shared.userDataRevision) { _, _ in Task { await loadEpisodes() } }
        .sheet(item: $sync) { seed in MacSyncSheet(series: series, seasons: seasons, preselected: seed.seasons) }
        .sheet(isPresented: $showPreset) { MacShowPresetSheet(series: series) }
        .sheet(isPresented: $paywall) { MacPaywall() }
    }

    private func load() async {
        guard let client = Session.shared.client, !offline else { loadOffline(); return }
        async let f = try? client.item(series.id)
        async let s = try? client.seasons(seriesId: series.id)
        async let n = try? client.nextUp(seriesId: series.id, limit: 1)
        let (full, ss, nn) = await (f, s, n)
        if let full { series = full }
        seasons = ss ?? []
        nextUp = nn?.first
        if season == nil || !seasons.contains(where: { $0.id == season }) {
            season = nextUp?.seasonId ?? seasons.first?.id
        }
        await loadEpisodes()
        if similar.isEmpty { similar = (try? await client.similar(series.id)) ?? [] }
    }

    private func loadEpisodes() async {
        guard !offline else { loadOffline(); return }
        guard let client = Session.shared.client, let sid = season else { return }
        let eps = (try? await client.episodes(seriesId: series.id, seasonId: sid)) ?? []
        if season == sid { episodes = eps }
        nextUp = (try? await client.nextUp(seriesId: series.id, limit: 1))?.first
    }

    private func loadOffline() {
        let dl = DownloadManager.shared
        if let c = dl.containers[series.id] { series = c }
        let eps = dl.episodes(forSeries: series.id).filter(\.isComplete).map(\.item)
        var seen = Set<String>()
        seasons = eps.compactMap { e in
            guard let id = e.seasonId, seen.insert(id).inserted else { return nil }
            return BaseItem(id: id, name: e.seasonName ?? "Season \(e.parentIndexNumber ?? 0)", type: .season)
        }
        if season == nil || !seasons.contains(where: { $0.id == season }) { season = seasons.first?.id }
        episodes = eps.filter { $0.seasonId == season }
        nextUp = eps.first { !$0.isPlayed }
    }
}

struct SyncSheetSeed: Identifiable {
    let id = UUID()
    let seasons: [String]
}

struct MacEpisodeCard: View {
    let episode: BaseItem
    @Environment(\.play) private var play
    @State private var hover = false

    var body: some View {
        Button { play(episode) } label: {
            VStack(alignment: .leading, spacing: 8) {
                // Fixed 16:9 tile whatever shape the picture is (some episodes
                // only have a poster or backdrop), so the grid stays aligned.
                Color.clear
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { ArtworkImage(episode.episodeStillURL(width: 800), placeholderIcon: "tv", maxPixel: 800) }
                    .clipped()
                    .overlay(alignment: .bottom) { if let p = episode.progress { WatchProgressBar(p).padding(8) } }
                    .overlay { MacPlayGlyph().opacity(hover ? 1 : 0) }
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 4) {
                            DownloadStateIcon(episode.id)
                            if episode.isPlayed {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.onCineraAccent, Color.cineraAccent)
                            }
                        }
                        .padding(8)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cineraStroke, lineWidth: 0.5))
                HStack(alignment: .firstTextBaseline) {
                    Text("\(episode.indexNumber.map { "\($0). " } ?? "")\(episode.displayName)")
                        .font(.headline).lineLimit(1)
                    Spacer()
                    Text(Fmt.runtime(episode.runtime) ?? "").font(.caption).foregroundStyle(.secondary)
                }
                Text(episode.overview ?? " ")
                    .font(.callout).foregroundStyle(.secondary)
                    .lineLimit(3, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .scaleEffect(hover ? 1.02 : 1)
        .animation(.spring(duration: 0.3), value: hover)
        .onHover { hover = $0 }
        .contextMenu {
            NavigationLink("Episode Details", value: episode)
            MacItemMenu(item: episode)
        }
    }
}

// MARK: - Sync sheet

struct MacSyncSheet: View {
    let series: BaseItem
    let seasons: [BaseItem]
    let preselected: [String]

    enum Mode: String, CaseIterable, Identifiable {
        case nextN, unwatched, all, seasons, episodes
        var id: String { rawValue }
        var title: String {
            switch self {
            case .nextN: return "Next unwatched episodes"
            case .unwatched: return "All unwatched episodes"
            case .all: return "Entire show"
            case .seasons: return "Chosen seasons"
            case .episodes: return "Chosen episodes"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .nextN
    @State private var count = 5
    @State private var chosenSeasons: Set<String> = []
    @State private var chosenEpisodes: Set<String> = []
    @State private var quality = DownloadManager.shared.defaultQuality
    @State private var keepSynced = false
    @State private var all: [BaseItem] = []
    @State private var loading = true
    @State private var busy = false
    @State private var error: String?
    @State private var showPaywall = false

    private var selection: [BaseItem] {
        switch mode {
        case .all: return all
        case .seasons: return all.filter { chosenSeasons.contains($0.seasonId ?? "") }
        case .unwatched: return all.filter { !$0.isPlayed }
        case .nextN: return Array(all.filter { !$0.isPlayed }.prefix(count))
        case .episodes: return all.filter { chosenEpisodes.contains($0.id) }
        }
    }

    var body: some View {
        let pro = ProStore.shared.isPro
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                ArtworkImage(series.imageURL(.primary, width: 200), placeholderIcon: "tv", maxPixel: 200)
                    .frame(width: 44, height: 66).clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading) {
                    Text("Download \(series.displayName)").font(.title3.bold())
                    Text("Choose what to keep on this Mac").foregroundStyle(.secondary)
                }
            }
            .padding(20)
            Form {
                Picker("Download", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                if mode == .nextN {
                    Stepper("Next \(count) episodes", value: $count, in: 1...30)
                }
                if mode == .seasons {
                    Section("Seasons") {
                        ForEach(seasons) { s in
                            Toggle(s.displayName, isOn: Binding(get: { chosenSeasons.contains(s.id) },
                                                                set: { if $0 { chosenSeasons.insert(s.id) } else { chosenSeasons.remove(s.id) } }))
                        }
                    }
                }
                if mode == .episodes {
                    Section("Episodes") {
                        ScrollView {
                            VStack(alignment: .leading) {
                                ForEach(all) { e in
                                    Toggle("\(e.episodeCode ?? "") · \(e.displayName)",
                                           isOn: Binding(get: { chosenEpisodes.contains(e.id) },
                                                         set: { if $0 { chosenEpisodes.insert(e.id) } else { chosenEpisodes.remove(e.id) } }))
                                }
                            }
                        }
                        .frame(height: 200)
                    }
                }
                Picker("Quality", selection: $quality) {
                    ForEach(DownloadQuality.allCases) { Text($0.label).tag($0) }
                }
                if mode != .episodes {
                    Toggle(isOn: Binding(get: { keepSynced && pro }, set: { v in if pro { keepSynced = v } else { showPaywall = true } })) {
                        HStack {
                            Text("Smart Sync — keep this up to date automatically")
                            if !pro { ProBadge() }
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            HStack {
                let sel = selection.filter { !DownloadManager.shared.isDownloaded($0.id) }
                let bytes = sel.reduce(Int64(0)) { $0 + quality.estimatedSize(for: $1) }
                if loading { ProgressView().controlSize(.small) }
                else {
                    Text("\(sel.count) episodes · ~\(bytes.byteString)" + (DownloadManager.availableBytes.map { " · \($0.byteString) free" } ?? ""))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(busy ? "Starting…" : "Download") { Task { await start() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(loading || busy || (sel.isEmpty && !keepSynced))
            }
            .padding(20)
        }
        .frame(width: 520, height: 560)
        .task {
            all = ((try? await Session.shared.client?.episodes(seriesId: series.id)) ?? []).filter { $0.locationType != "Virtual" }
            loading = false
        }
        .onAppear {
            if !preselected.isEmpty { mode = .seasons; chosenSeasons = Set(preselected) }
            if let rule = DownloadManager.shared.rules[series.id] {
                keepSynced = true
                quality = rule.quality
                if let n = rule.limit { mode = .nextN; count = n } else if rule.unwatchedOnly { mode = .unwatched }
            }
        }
        .sheet(isPresented: $showPaywall) { MacPaywall() }
    }

    private func start() async {
        busy = true
        let scope: SyncScope
        var unwatched = false
        var limit: Int?
        switch mode {
        case .all: scope = .series
        case .seasons: scope = .seasons(Array(chosenSeasons))
        case .unwatched: scope = .series; unwatched = true
        case .nextN: scope = .series; limit = count
        case .episodes: scope = .episodes(selection)
        }
        do {
            let keep = keepSynced && ProStore.shared.isPro && mode != .episodes
            try await DownloadManager.shared.sync(SyncRequest(seriesId: series.id, scope: scope, unwatchedOnly: unwatched,
                                                              limit: limit, quality: quality, keepSynced: keep), series: series)
            if !keep { DownloadManager.shared.removeRule(seriesId: series.id) }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
    }
}

struct MacWatchlistButton: View {
    let item: BaseItem
    var body: some View {
        let on = Watchlist.shared.contains(item.id)
        MacRoundButton(icon: on ? "bookmark.fill" : "bookmark", help: on ? "Remove from Watchlist" : "Add to Watchlist", active: on) {
            Task { await Watchlist.shared.toggle(item) }
        }
        .disabled(Connectivity.shared.isOffline)
        .task { if !Watchlist.shared.loaded { await Watchlist.shared.load() } }
    }
}

struct MacPersonDetail: View {
    let person: BaseItem
    @State private var full: BaseItem?
    @State private var credits: [BaseItem] = []

    var body: some View {
        let p = full ?? person
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                HStack(alignment: .top, spacing: 32) {
                    ArtworkImage(p.imageURL(.primary, width: 600), placeholderIcon: "person.fill", maxPixel: 600)
                        .frame(width: 220, height: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(p.displayName).font(.system(size: 40, weight: .bold, design: .serif))
                        if let born = p.premiereDate {
                            Text("Born \(born.formatted(date: .long, time: .omitted))" + (p.productionLocations?.first.map { " · \($0)" } ?? ""))
                                .foregroundStyle(.secondary)
                        }
                        if let o = p.overview {
                            Text(o).foregroundStyle(.secondary).lineSpacing(3).textSelection(.enabled).frame(maxWidth: 700, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, 40)
                .padding(.top, 30)
                grid("Films", credits.filter(\.isMovie))
                grid("TV Shows", credits.filter(\.isSeries))
            }
            .padding(.bottom, 40)
        }
        .navigationTitle(p.displayName)
        .task {
            guard let client = Session.shared.client else { return }
            async let f = try? client.item(person.id)
            async let c = try? client.personItems(person.id)
            full = await f
            credits = await c ?? []
        }
    }

    @ViewBuilder
    private func grid(_ title: String, _ items: [BaseItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).sectionTitleStyle()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 20, alignment: .top)], spacing: 22) {
                    ForEach(items) { item in
                        NavigationLink(value: item) { PosterCard(item, width: 150) }.buttonStyle(.plain).hoverLift()
                            .contextMenu { MacItemMenu(item: item) }
                    }
                }
            }
            .padding(.horizontal, 40)
        }
    }
}

struct MacCollectionDetail: View {
    @State private var collection: BaseItem
    @State private var items: [BaseItem] = []
    @Environment(\.play) private var play

    init(seed: BaseItem) { _collection = State(initialValue: seed) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                MacDetailHeader(item: collection) {
                    TitleLogo(item: collection, maxWidth: 460, maxHeight: 140, alignment: .leading)
                    Text("\(items.count) titles").foregroundStyle(.secondary)
                    if let o = collection.overview { Text(o).foregroundStyle(.white.opacity(0.75)).lineLimit(4) }
                } actions: {
                    HStack(spacing: 12) {
                        if let first = items.first(where: { !$0.isPlayed }) ?? items.first {
                            MacPlayButton(title: "Play \(first.displayName)") { play(first) }
                        }
                        MacWatchlistButton(item: collection)
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 22, alignment: .top)], spacing: 26) {
                    ForEach(items) { item in
                        NavigationLink(value: item) { PosterCard(item, width: 160) }.buttonStyle(.plain).hoverLift(1.03)
                            .contextMenu { MacItemMenu(item: item) }
                    }
                }
                .padding(.horizontal, 40)
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbarScrim()
        .navigationTitle(collection.displayName)
        .task {
            guard let client = Session.shared.client else { return }
            if let full = try? await client.item(collection.id) { collection = full }
            items = (try? await client.collectionItems(collection.id)) ?? []
        }
    }
}

struct MacExtras: View {
    let item: BaseItem
    @State private var trailers: [BaseItem] = []
    @State private var extras: [BaseItem] = []
    @Environment(\.play) private var play
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if !trailers.isEmpty || !(item.remoteTrailers ?? []).isEmpty {
                HStack(spacing: 10) {
                    ForEach(trailers) { t in Button { play(t, from: 0) } label: { Label(t.name ?? "Trailer", systemImage: "play.rectangle") } }
                    ForEach(Array((item.remoteTrailers ?? []).prefix(3).enumerated()), id: \.offset) { _, t in
                        if let s = t.url, let url = URL(string: s) {
                            Button { openURL(url) } label: { Label(t.name ?? "Trailer", systemImage: "play.rectangle.on.rectangle") }
                        }
                    }
                }
                .controlSize(.large)
                .padding(.horizontal, 40)
            }
            if !extras.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Extras").sectionTitleStyle().padding(.horizontal, 40)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 18) {
                            ForEach(extras) { e in
                                Button { play(e, from: 0) } label: { LandscapeCard(e, width: 260) }
                                    .buttonStyle(.plain).hoverLift()
                            }
                        }
                        .padding(.horizontal, 40)
                    }
                }
            }
            let chapters = item.chapters ?? []
            if chapters.count > 1, item.isPlayable {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Chapters").sectionTitleStyle().padding(.horizontal, 40)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 16) {
                            ForEach(Array(chapters.enumerated()), id: \.offset) { i, ch in
                                let start = Double(ch.startPositionTicks ?? 0) / 10_000_000
                                Button { play(item, from: start) } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ArtworkImage(ch.imageTag != nil ? Session.shared.client?.chapterImageURL(itemId: item.id, index: i, tag: ch.imageTag) : item.imageURL(.backdrop, width: 400), maxPixel: 400)
                                            .frame(width: 200, height: 112)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        Text(ch.name ?? "Chapter \(i + 1)").font(.callout.weight(.semibold)).lineLimit(1)
                                        Text(Fmt.clock(start)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    }
                                    .frame(width: 200, alignment: .leading)
                                }
                                .buttonStyle(.plain).hoverLift()
                            }
                        }
                        .padding(.horizontal, 40)
                    }
                }
            }
        }
        .task(id: item.id) {
            guard let client = Session.shared.client, !Connectivity.shared.isOffline else { return }
            if (item.localTrailerCount ?? 0) > 0 { trailers = (try? await client.localTrailers(item.id)) ?? [] }
            if (item.specialFeatureCount ?? 0) > 0 { extras = (try? await client.specialFeatures(item.id)) ?? [] }
        }
    }
}

struct MacShowPresetSheet: View {
    let series: BaseItem
    @State private var preset: ShowPreset
    @Environment(\.dismiss) private var dismiss

    init(series: BaseItem) {
        self.series = series
        _preset = State(initialValue: ShowPresets.shared.presets[series.id] ?? ShowPreset())
    }

    var body: some View {
        let langs = MacLanguages.list
        VStack(spacing: 0) {
            Form {
                Section("Playback for \(series.displayName)") {
                    Picker("Audio language", selection: $preset.audioLanguage) {
                        Text("App default").tag(String?.none)
                        ForEach(langs, id: \.0) { Text($0.1).tag(String?.some($0.0)) }
                    }
                    Picker("Subtitles", selection: $preset.subtitleLanguage) {
                        Text("App default").tag(String?.none)
                        Text("Off").tag(String?.some("off"))
                        ForEach(langs, id: \.0) { Text($0.1).tag(String?.some($0.0)) }
                    }
                    Picker("Intros", selection: $preset.skipIntros) {
                        Text("App default").tag(String?.none)
                        ForEach(SkipMode.allCases) { Text($0.label).tag(String?.some($0.rawValue)) }
                    }
                    Picker("Quality", selection: $preset.bitrate) {
                        Text("App default").tag(Int?.none)
                        ForEach(Bitrate.allCases) { Text($0.label).tag(Int?.some($0.rawValue)) }
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Reset") { preset = ShowPreset() }.disabled(preset.isEmpty)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { ShowPresets.shared.set(preset, for: series.id); dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 460, height: 380)
    }
}

enum MacLanguages {
    static let list: [(String, String)] = ["eng", "spa", "fra", "deu", "ita", "por", "nld", "swe", "nor", "dan", "fin", "pol", "rus", "jpn", "kor", "chi", "hin", "ara", "tur"]
        .map { ($0, Locale.current.localizedString(forLanguageCode: $0) ?? $0) }.sorted { $0.1 < $1.1 }
}
