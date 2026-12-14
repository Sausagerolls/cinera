import SwiftUI
import CineraCore

struct MacItemDetail: View {
    let item: BaseItem
    var body: some View {
        switch item.type {
        case .episode where item.seriesId != nil:
            // Episodes open on their show's page, details beside the list.
            MacSeriesDetail(seed: BaseItem(id: item.seriesId!, name: item.seriesName, type: .series),
                            initialSeason: item.seasonId, focusEpisode: item)
        case .series: MacSeriesDetail(seed: item)
        case .person: MacPersonDetail(person: item)
        case .boxSet: MacCollectionDetail(seed: item)
        case .playlist: MacPlaylistDetail(playlist: item)
        case .season:
            if let sid = item.seriesId {
                MacSeriesDetail(seed: BaseItem(id: sid, name: item.seriesName, type: .series), initialSeason: item.id)
            } else { MacTitleDetail(seed: item) }
        default: MacTitleDetail(seed: item)
        }
    }
}

// MARK: - Shared pieces

/// Transparent toolbar over the banner (the banner carries its own shade);
/// the normal toolbar background returns once the banner scrolls away, so
/// nothing is shaded over the content below.
private struct HeroToolbar: ViewModifier {
    @State private var pastHero = false
    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 530 } action: { _, past in
                if past != pastHero { pastHero = past }
            }
            .toolbarBackgroundVisibility(pastHero ? .visible : .hidden, for: .windowToolbar)
            // Fixed shade under the toolbar while any of the banner is behind it.
            .toolbarScrim(!pastHero)
    }
}

extension View {
    func heroToolbar() -> some View { modifier(HeroToolbar()) }
}

/// Wide backdrop header with title block bottom-left.
struct MacDetailHeader<Info: View, Actions: View>: View {
    /// How far the banner reaches up behind the window toolbar.
    static var toolbarOverlap: CGFloat { 60 }
    let item: BaseItem
    @ViewBuilder var info: Info
    @ViewBuilder var actions: Actions

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear.frame(minWidth: 0, maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 14) {
                info
                actions
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.bottom, 64)
            .environment(\.colorScheme, .dark)
        }
        .frame(height: 580)
        // The picture runs up behind the (transparent) toolbar, as on Home.
        // Only the background extends; the buttons stay where they're drawn.
        .background(alignment: .bottom) {
            // Taller than the header, so it reaches up under the toolbar
            // (the page's scroll view lets it draw there).
            HeroBackdrop(item.imageURL(.backdrop, width: 2400), fadeStart: 0.74, topShade: false)
                .frame(height: 580 + Self.toolbarOverlap)
        }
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
        ].filter { !$0.1.isEmpty } + item.mediaInfoRows
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            ForEach(rows, id: \.0) { r in
                GridRow(alignment: .firstTextBaseline) {
                    Text(r.0).foregroundStyle(.secondary).gridColumnAlignment(.leading)
                    Text(r.1).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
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
                    .padding(.leading, 16)
                    .padding(.trailing, 40)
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
        .scrollClipDisabled()
        .heroToolbar()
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
    @State private var selectedEpisode: BaseItem?
    @Environment(\.play) private var play

    init(seed: BaseItem, initialSeason: String? = nil, focusEpisode: BaseItem? = nil) {
        _series = State(initialValue: seed)
        _season = State(initialValue: initialSeason ?? focusEpisode?.seasonId)
        _selectedEpisode = State(initialValue: focusEpisode)
    }

    private var offline: Bool { Connectivity.shared.isOffline }

    var body: some View {
        // Page and episode panel side by side: the page narrows to make room.
        // (Floating the panel over the page let the page's scroll view take
        // its clicks; the system inspector widened the window instead.)
        HStack(spacing: 0) {
        ScrollViewReader { proxy in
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
                    // Scrolling row of seasons: a segmented control sized to
                    // fit every season (South Park has 27) forced the whole
                    // page wider than the window.
                    HStack(spacing: 12) {
                        ScrollViewReader { seasonProxy in
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(seasons) { sn in
                                        Chip(title: sn.displayName, selected: sn.id == season) {
                                            withAnimation(.snappy) { season = sn.id }
                                        }
                                        .id(sn.id)
                                    }
                                }
                                .padding(.vertical, 2)
                                .padding(.horizontal, 24)
                            }
                            .fadedEdges()
                            .frame(minWidth: 0, maxWidth: .infinity)
                            .onAppear {
                                if let sid = season { seasonProxy.scrollTo(sid, anchor: .center) }
                            }
                            .onChange(of: season) { _, sid in
                                if let sid { withAnimation { seasonProxy.scrollTo(sid, anchor: .center) } }
                            }
                        }
                        if let sid = season, !offline {
                            Button { sync = SyncSheetSeed(seasons: [sid]) } label: { Label("Download Season", systemImage: "arrow.down.circle") }
                                .fixedSize()
                        }
                    }
                    .padding(.horizontal, 40)
                }

                MacExtras(item: series)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 22, alignment: .top)], spacing: 26) {
                    ForEach(episodes) { e in
                        MacEpisodeCard(episode: e, selected: selectedEpisode?.id == e.id) {
                            withAnimation(.snappy) { selectedEpisode = e }
                        }
                        .id(e.id)
                    }
                }
                .padding(.horizontal, 40)
                // Rebuild the grid when the panel opens or closes: on macOS a
                // lazy grid that reflows (3 ↔ 2 columns) keeps its old click
                // targets, so clicks landed on the wrong episode.
                .id(selectedEpisode == nil ? "wide" : "narrow")
                .animation(.easeInOut(duration: 0.2), value: episodes.map(\.id))

                MacCastRail(people: series.people ?? [])
                MacRail(title: "More Like This", items: similar, style: .poster)
            }
            .padding(.bottom, 40)
        }
        .scrollClipDisabled()
        .heroToolbar()
        .onChange(of: episodes.map(\.id)) { _, ids in
            // Arriving from an episode elsewhere: bring it into view.
            if let id = selectedEpisode?.id, ids.contains(id) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    withAnimation(.easeInOut) { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
        }

        if let ep = selectedEpisode {
            MacEpisodeInspector(episode: ep, episodes: episodes) { next in
                withAnimation(.snappy) { selectedEpisode = next }
            }
            .frame(width: MacEpisodeInspector.width)
            .frame(maxHeight: .infinity)
            .background(Color.cineraPanel)
            .overlay(alignment: .leading) { Rectangle().fill(Color.cineraStroke).frame(width: 1) }
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }
        }
        .animation(.snappy(duration: 0.3), value: selectedEpisode?.id)
        .navigationTitle(series.displayName)
        .task(id: series.id) { await load() }
        .onChange(of: season) { _, _ in Task { await loadEpisodes() } }
        .onChange(of: LibraryStore.shared.userDataRevision) { _, _ in Task { await loadEpisodes() } }
        .onChange(of: DownloadManager.shared.records.count) { _, _ in if offline { Task { await loadEpisodes() } } }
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
        let eps: [BaseItem]
        do { eps = try await client.episodes(seriesId: series.id, seasonId: sid) }
        catch { DebugLog.write("[Series] episodes failed \(series.id) season=\(sid): \(error)"); eps = [] }
        DebugLog.write("[Series] \(series.id) season=\(sid) episodes=\(eps.count) current=\(season ?? "-")")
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
    var selected = false
    let showDetails: () -> Void
    @Environment(\.play) private var play
    @State private var hover = false
    @State private var captionHover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Picture plays. Fixed 16:9 tile whatever shape the picture is
            // (some episodes only have a poster or backdrop).
            Button { play(episode) } label: {
                Color.clear
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { ArtworkImage(episode.episodeStillURL(width: 800), placeholderIcon: "tv", maxPixel: 800).spoilerBlur(episode) }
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
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(selected ? Color.cineraAccent : Color.cineraStroke, lineWidth: selected ? 3 : 0.5))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Play")
            .onHover { hover = $0 }

            // Text opens the episode's details beside the episode list.
            Button(action: showDetails) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(episode.indexNumber.map { "\($0). " } ?? "")\(episode.displayName)")
                            .font(.headline).lineLimit(1)
                            .underline(captionHover)
                            .foregroundStyle(selected ? Color.cineraAccent : .primary)
                        Spacer()
                        Text(Fmt.runtime(episode.runtime) ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(episode.overview ?? " ")
                        .font(.callout).foregroundStyle(.secondary)
                        .spoilerBlur(episode, text: true)
                        .lineLimit(3, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Episode Details")
            .onHover { h in
                captionHover = h
                if h { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
        }
        .scaleEffect(hover ? 1.02 : 1)
        .animation(.spring(duration: 0.3), value: hover)
        .contextMenu {
            Button("Episode Details", action: showDetails)
            MacItemMenu(item: episode)
        }
    }
}

/// Episode details in a side panel on the show page, so you never leave the
/// show to read about one episode.
struct MacEpisodeInspector: View {
    static let width: CGFloat = 360
    let episode: BaseItem
    let episodes: [BaseItem]
    let select: (BaseItem?) -> Void
    @State private var full: BaseItem?
    @Environment(\.play) private var play

    private var item: BaseItem { full?.id == episode.id ? full! : episode }
    private var index: Int? { episodes.firstIndex { $0.id == episode.id } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button { if let i = index, i > 0 { select(episodes[i - 1]) } } label: { Image(systemName: "chevron.left") }
                        .disabled((index ?? 0) == 0)
                        .help("Previous Episode")
                    Button { if let i = index, i + 1 < episodes.count { select(episodes[i + 1]) } } label: { Image(systemName: "chevron.right") }
                        .disabled(index.map { $0 + 1 >= episodes.count } ?? true)
                        .help("Next Episode")
                    Spacer()
                    Button { select(nil) } label: { Image(systemName: "xmark") }.help("Close")
                        .keyboardShortcut(.cancelAction)
                }
                .buttonStyle(.borderless)
                .font(.headline)

                Button { play(item) } label: {
                    Color.clear.aspectRatio(16 / 9, contentMode: .fit)
                        .overlay { ArtworkImage(item.episodeStillURL(width: 900), placeholderIcon: "tv", maxPixel: 900).spoilerBlur(item) }
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(alignment: .bottom) { if let p = item.progress { WatchProgressBar(p).padding(8) } }
                        .overlay { MacPlayGlyph() }
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.episodeCode ?? "").font(.caption.weight(.semibold)).foregroundStyle(Color.cineraAccent)
                    Text(item.displayName).font(.title2.weight(.bold)).fixedSize(horizontal: false, vertical: true)
                    Text([Fmt.airDate(item.premiereDate), Fmt.runtime(item.runtime), item.officialRating].compactMap { $0 }.joined(separator: "  ·  "))
                        .font(.callout).foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    MacPlayButton(title: item.progress != nil ? "Resume" : "Play") { play(item) }
                    if item.progress != nil {
                        MacRoundButton(icon: "arrow.counterclockwise", help: "Play from Beginning") { play(item, from: 0) }
                    }
                    MacDownloadButton(item: item)
                    MacRoundButton(icon: item.isPlayed ? "checkmark.circle.fill" : "checkmark.circle",
                                   help: item.isPlayed ? "Mark Unwatched" : "Mark Watched", active: item.isPlayed) {
                        Task { if await LibraryStore.shared.setPlayed(item, !item.isPlayed) { await load() } }
                    }
                    .disabled(Connectivity.shared.isOffline)
                }
                if let rem = Fmt.remaining(item) { Text(rem).font(.caption).foregroundStyle(.secondary) }

                if !item.qualityBadges.isEmpty {
                    HStack(spacing: 6) { ForEach(item.qualityBadges, id: \.self) { QualityBadge($0) } }
                }
                if let o = item.overview {
                    Text(o).foregroundStyle(.secondary).lineSpacing(3).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .spoilerBlur(item, text: true)
                }
                MediaInfoList(item: item, labelWidth: 90, font: .callout).padding(.top, 4)

                let chapters = item.chapters ?? []
                if chapters.count > 1 {
                    Text("Chapters").font(.headline).padding(.top, 6)
                    ForEach(Array(chapters.enumerated()), id: \.offset) { i, ch in
                        let start = Double(ch.startPositionTicks ?? 0) / 10_000_000
                        Button { play(item, from: start) } label: {
                            HStack {
                                Text(ch.name ?? "Chapter \(i + 1)").lineLimit(1)
                                Spacer()
                                Text(Fmt.clock(start)).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                let guests = (item.people ?? []).filter { $0.type == "GuestStar" || $0.type == "Actor" }.prefix(8)
                if !guests.isEmpty {
                    Text("Cast").font(.headline).padding(.top, 6)
                    ForEach(Array(guests)) { p in
                        NavigationLink(value: BaseItem(person: p)) {
                            HStack(spacing: 10) {
                                ArtworkImage(Session.shared.client?.personImageURL(p), placeholderIcon: "person.fill", maxPixel: 120)
                                    .frame(width: 32, height: 32).clipShape(Circle())
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(p.name ?? "").font(.callout)
                                    Text(p.role ?? "").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(18)
        }
        .task(id: episode.id) { await load() }
    }

    private func load() async {
        guard let client = Session.shared.client, !Connectivity.shared.isOffline,
              let f = try? await client.item(episode.id) else { return }
        full = f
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
    @State private var removeWatched = false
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
                    Section {
                        Toggle(isOn: Binding(get: { keepSynced && pro }, set: { v in if pro { keepSynced = v } else { showPaywall = true } })) {
                            HStack { Label("Keep in Sync", systemImage: "arrow.triangle.2.circlepath"); if !pro { ProBadge() } }
                        }
                        Toggle(isOn: Binding(get: { removeWatched && pro }, set: { v in if pro { removeWatched = v } else { showPaywall = true } })) {
                            HStack { Label("Remove When Watched", systemImage: "arrow.3.trianglepath"); if !pro { ProBadge() } }
                        }
                    } header: { Text("Smart Sync") } footer: {
                        Text(mode == .nextN
                             ? "Keep in Sync downloads new episodes as they're added. Remove When Watched deletes watched episodes and downloads the next ones, so \(count) are always ready."
                             : "Keep in Sync downloads new episodes as they're added. Remove When Watched deletes episodes once you've watched them.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if DownloadManager.shared.rules[series.id] != nil {
                    Button("Stop Syncing This Show", role: .destructive) {
                        DownloadManager.shared.removeRule(seriesId: series.id)
                        dismiss()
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
                    .disabled(loading || busy || (sel.isEmpty && !keepSynced && !removeWatched))
            }
            .padding(20)
        }
        .frame(width: 520, height: 640)
        .task {
            all = ((try? await Session.shared.client?.episodes(seriesId: series.id)) ?? []).filter { $0.locationType != "Virtual" }
            loading = false
        }
        .onAppear {
            if !preselected.isEmpty { mode = .seasons; chosenSeasons = Set(preselected) }
            if let rule = DownloadManager.shared.rules[series.id] {
                keepSynced = rule.downloadsNew
                removeWatched = rule.deleteWatched
                quality = rule.quality
                if let n = rule.limit { mode = .nextN; count = n }
                else if rule.unwatchedOnly { mode = .unwatched }
                else if let s = rule.seasonIds { mode = .seasons; chosenSeasons = Set(s) }
                else { mode = .all }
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
            let remove = removeWatched && ProStore.shared.isPro && mode != .episodes
            try await DownloadManager.shared.sync(SyncRequest(seriesId: series.id, scope: scope, unwatchedOnly: unwatched,
                                                              limit: limit, quality: quality, keepSynced: keep,
                                                              removeWatched: remove), series: series)
            if !keep && !remove { DownloadManager.shared.removeRule(seriesId: series.id) }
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
        .scrollClipDisabled()
        .heroToolbar()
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

// MARK: - Playlists

struct MacPlaylistsView: View {
    @State private var playlists: [BaseItem] = []
    @State private var loaded = false
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 22, alignment: .top)], spacing: 26) {
                ForEach(playlists) { p in
                    NavigationLink(value: p) {
                        VStack(alignment: .leading, spacing: 6) {
                            Color.clear.aspectRatio(16 / 9, contentMode: .fit)
                                .overlay {
                                    ArtworkImage(p.imageURL(.primary, width: 700) ?? p.imageURL(.backdrop, width: 700),
                                                 placeholderIcon: "music.note.list", maxPixel: 700)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            Text(p.displayName).font(.headline).lineLimit(1)
                            Text("\(p.childCount ?? 0) items").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .hoverLift(1.03)
                }
            }
            .padding(32)
            if loaded && playlists.isEmpty {
                ContentUnavailableView("No Playlists", systemImage: "music.note.list",
                                       description: Text("Playlists you make in Jellyfin appear here."))
                    .padding(.top, 80)
            }
        }
        .navigationTitle("Playlists")
        .task {
            playlists = (try? await Session.shared.client?.playlists()) ?? []
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "shotPlaylistDownload"), let p = playlists.first {
                DebugLog.write("[Shot] playlists: \(playlists.map { $0.displayName })")
                await DeepLink.shared.open(id: p.id)
            }
            #endif
            loaded = true
        }
    }
}

struct MacPlaylistDetail: View {
    let playlist: BaseItem
    @State private var items: [BaseItem] = []
    @State private var summary = ""
    @State private var downloading = false
    @State private var paywall = false
    @State private var name: String?
    @State private var renaming = false
    @State private var confirmDelete = false
    @Environment(\.play) private var play
    @Environment(\.dismiss) private var dismiss
    private var store: PlaylistStore { PlaylistStore.shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(name ?? playlist.displayName).font(.system(size: 36, weight: .bold, design: .serif))
                    Text(summary).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        MacPlayButton(title: "Play") { play.queue(items) }
                        Button { play.queue(items.shuffled()) } label: { Label("Shuffle", systemImage: "shuffle") }
                            .controlSize(.large)
                        if !Connectivity.shared.isOffline {
                            let synced = DownloadManager.shared.playlistRules[playlist.id] != nil
                            Button { downloading = true } label: {
                                Label(synced ? "Smart Sync" : "Download",
                                      systemImage: synced ? "arrow.triangle.2.circlepath.circle.fill" : "arrow.down.circle")
                            }
                            .controlSize(.large)
                            .help("Download this playlist")
                        }
                    }
                    .disabled(!items.contains(where: \.isPlayable))
                }
                // Lazy: long playlists only build the rows on screen.
                LazyVStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.playlistItemId) { i, item in
                        MacPlaylistEntry(index: i, item: item, count: items.count,
                                         play: { play.queue(items, at: i) },
                                         move: { move(i, to: $0) },
                                         remove: {
                                             items.remove(at: i)
                                             Task { await store.remove([item], from: playlist) }
                                         })
                    }
                }
            }
            .padding(40)
        }
        .navigationTitle(name ?? playlist.displayName)
        .toolbar {
            if !Connectivity.shared.isOffline {
                Menu {
                    Button("Rename\u{2026}") { renaming = true }
                    Button("Delete Playlist\u{2026}", role: .destructive) { confirmDelete = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .help("Playlist options")
            }
        }
        .sheet(isPresented: $renaming) { RenamePlaylistSheet(playlist: playlist) { name = $0 } }
        .sheet(isPresented: $downloading) {
            PlaylistDownloadSheet(playlist: playlist) { downloading = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { paywall = true } }
        }
        .sheet(isPresented: $paywall) { MacPaywall() }
        #if DEBUG
        .task { if UserDefaults.standard.bool(forKey: "shotPlaylistDownload") { try? await Task.sleep(for: .seconds(3)); downloading = true } }
        #endif
        .confirmationDialog("Delete \(name ?? playlist.displayName)?", isPresented: $confirmDelete) {
            Button("Delete Playlist", role: .destructive) { Task { await store.delete(playlist); dismiss() } }
        } message: { Text("The titles stay in your library.") }
        .task(id: store.revision) { items = (try? await Session.shared.client?.playlistItems(playlist.id)) ?? items }
        .onChange(of: items, initial: true) { _, list in summary = PlaylistSummary.text(list) }
    }

    private func move(_ from: Int, to: Int) {
        guard items.indices.contains(from), items.indices.contains(to) else { return }
        let entry = items.remove(at: from)
        items.insert(entry, at: to)
        Task { await store.move(entry, in: playlist, to: to) }
    }
}

/// One playlist entry with its menu and divider, as a single view so the
/// lazy stack can build it on demand.
private struct MacPlaylistEntry: View {
    let index: Int
    let item: BaseItem
    let count: Int
    let play: () -> Void
    let move: (Int) -> Void
    let remove: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if item.isAudio {
                    AudioEntryRow(item: item).padding(.vertical, 8)
                } else {
                    MacPlaylistRow(index: index + 1, item: item, action: play)
                }
            }
            .contextMenu {
                if !item.isAudio { MacItemMenu(item: item); Divider() }
                Button("Move Up") { move(index - 1) }.disabled(index == 0)
                Button("Move Down") { move(index + 1) }.disabled(index == count - 1)
                Button("Move to Top") { move(0) }.disabled(index == 0)
                Button("Remove from Playlist", role: .destructive, action: remove)
            }
            Divider().opacity(0.4)
        }
    }
}

private struct MacPlaylistRow: View {
    let index: Int
    let item: BaseItem
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        HStack(spacing: 14) {
            Text("\(index)").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
            Button(action: action) {
                Color.clear.frame(width: 128, height: 72)
                    .overlay { ArtworkImage(item.isEpisode ? item.episodeStillURL(width: 400) : item.imageURL(.thumb, width: 400), maxPixel: 400).spoilerBlur(item) }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay { MacPlayGlyph().scaleEffect(0.7).opacity(hover ? 1 : 0) }
                    .overlay(alignment: .bottom) { if let p = item.progress { WatchProgressBar(p).padding(4) } }
            }
            .buttonStyle(.plain)
            NavigationLink(value: item) { MacCaptionLink(item: item, width: 360) }.buttonStyle(.plain)
            Spacer()
            Text(Fmt.runtime(item.runtime) ?? "").foregroundStyle(.secondary).font(.callout)
            if item.isPlayed { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.cineraAccent) }
        }
        .padding(.vertical, 8)
        .background(hover ? Color.white.opacity(0.04) : .clear)
        .onHover { hover = $0 }
    }
}
