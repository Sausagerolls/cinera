import SwiftUI
import CineraCore

struct SeriesDetailView: View {
    @State private var series: BaseItem
    @State private var seasons: [BaseItem] = []
    @State private var selectedSeason: String?
    @State private var episodes: [BaseItem] = []
    @State private var nextUp: BaseItem?
    @State private var similar: [BaseItem] = []
    @State private var loadingEpisodes = false
    @State private var syncSheet: SyncSheetConfig?
    @State private var showPreset = false
    @State private var showPaywall = false
    @Environment(PlayerPresenter.self) private var presenter
    @Environment(\.horizontalSizeClass) private var hSize

    @State private var episodeSheet: BaseItem?

    init(seed: BaseItem, initialSeasonId: String? = nil, focusEpisode: BaseItem? = nil) {
        _series = State(initialValue: seed)
        _selectedSeason = State(initialValue: initialSeasonId ?? focusEpisode?.seasonId)
        _episodeSheet = State(initialValue: focusEpisode)
    }

    private var regular: Bool { hSize == .regular }
    private var offline: Bool { Connectivity.shared.isOffline }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                ZStack(alignment: .bottom) {
                    DetailBackdrop(item: series, height: regular ? 520 : 430)
                    header
                }
                actions
                if let o = series.overview, !o.isEmpty {
                    OverviewText(text: o).padding(.horizontal, 20).frame(maxWidth: 760, alignment: .leading)
                }
                ExtrasSection(item: series)
                seasonPicker
                episodeList
                CastRail(people: series.people ?? [])
                InfoGrid(item: series)
                SimilarRail(items: similar)
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task(id: series.id) { await load() }
        .onChange(of: selectedSeason) { _, _ in Task { await loadEpisodes() } }
        .onChange(of: presenter.request == nil) { _, closed in if closed { Task { await refreshProgress() } } }
        .onChange(of: LibraryStore.shared.userDataRevision) { _, _ in Task { await refreshProgress() } }
        .onChange(of: DownloadManager.shared.records.count) { _, _ in if offline { loadOffline() } }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { if ProStore.shared.isPro { showPreset = true } else { showPaywall = true } } label: {
                    Image(systemName: ShowPresets.shared.preset(for: series.id) == nil ? "slider.horizontal.3" : "slider.horizontal.below.square.filled.and.square")
                }
                .accessibilityLabel("Playback preferences for this show")
            }
        }
        .sheet(isPresented: $showPreset) { ShowPresetSheet(series: series) }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .sheet(item: $episodeSheet) { ep in
            EpisodeSheet(episode: ep, episodes: episodes) { episodeSheet = $0 }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $syncSheet) { cfg in
            SyncSheet(series: series, seasons: seasons, config: cfg)
        }
    }

    private var header: some View {
        VStack(alignment: regular ? .leading : .center, spacing: 10) {
            TitleLogo(item: series, maxWidth: regular ? 420 : 280, maxHeight: 120, alignment: regular ? .leading : .center)
            Text(Fmt.metaLine(series))
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, alignment: regular ? .leading : .center)
        .padding(.horizontal, regular ? 40 : 20)
    }

    private var actions: some View {
        VStack(spacing: 18) {
            if let next = nextUp ?? episodes.first(where: { !$0.isPlayed }) ?? episodes.first {
                VStack(spacing: 8) {
                    PrimaryButton(title: playTitle(next), icon: "play.fill") { presenter.play(next) }
                    if let p = next.progress {
                        HStack(spacing: 10) {
                            WatchProgressBar(p)
                            Text(Fmt.remaining(next) ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: 420)
            }
            HStack(spacing: 18) {
                ActionCircle(icon: syncIcon, label: syncLabel, active: DownloadManager.shared.rules[series.id] != nil) {
                    syncSheet = SyncSheetConfig(preselectedSeasons: [])
                }
                .disabled(offline)
                WatchlistActionCircle(item: series)
                ActionCircle(icon: series.isPlayed ? "checkmark.circle.fill" : "checkmark.circle",
                             label: series.isPlayed ? "Watched" : "Unwatched", active: series.isPlayed) {
                    Task {
                        if await LibraryStore.shared.setPlayed(series, !series.isPlayed) { await load() }
                    }
                }
                .disabled(offline)
                ActionCircle(icon: series.isFavorite ? "heart.fill" : "heart", label: "Favourite", active: series.isFavorite) {
                    Task {
                        if let v = await LibraryStore.shared.toggleFavourite(series) {
                            series.userData = series.userData ?? UserItemData()
                            series.userData?.isFavorite = v
                        }
                    }
                }
                .disabled(offline)
            }
        }
        .frame(maxWidth: .infinity, alignment: regular ? .leading : .center)
        .padding(.horizontal, regular ? 40 : 20)
    }

    private var syncIcon: String {
        if DownloadManager.shared.rules[series.id] != nil { return "arrow.triangle.2.circlepath.circle.fill" }
        return DownloadManager.shared.downloadedCount(forSeries: series.id) > 0 ? "arrow.down.circle.fill" : "arrow.down.circle"
    }

    private var syncLabel: String {
        let n = DownloadManager.shared.downloadedCount(forSeries: series.id)
        if DownloadManager.shared.rules[series.id] != nil { return "Smart Sync" }
        return n > 0 ? "\(n) Downloaded" : "Download"
    }

    private func playTitle(_ e: BaseItem) -> String {
        let code = [e.parentIndexNumber.map { "S\($0)" }, e.indexNumber.map { "E\($0)" }].compactMap { $0 }.joined()
        return (e.progress != nil ? "Resume " : "Play ") + code
    }

    @ViewBuilder
    private var seasonPicker: some View {
        if seasons.count > 1 {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(seasons) { s in
                            Chip(title: s.displayName, selected: s.id == selectedSeason) {
                                withAnimation(.snappy) { selectedSeason = s.id }
                            }
                            .id(s.id)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .fadedEdges(20)
                .onAppear { if let id = selectedSeason { proxy.scrollTo(id, anchor: .center) } }
                .onChange(of: selectedSeason) { _, id in
                    if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
                }
            }
        } else if let s = seasons.first {
            Text(s.displayName).sectionTitleStyle().padding(.horizontal, 20)
        }
    }

    private var episodeList: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let sid = selectedSeason, !offline {
                HStack {
                    let unwatched = episodes.filter { !$0.isPlayed }.count
                    Text("\(episodes.count) episodes\(unwatched > 0 && unwatched < episodes.count ? " · \(unwatched) unwatched" : "")")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        Button("Download Season", systemImage: "arrow.down.circle") {
                            syncSheet = SyncSheetConfig(preselectedSeasons: [sid])
                        }
                        Button("Mark Season Watched", systemImage: "checkmark.circle") {
                            Task {
                                if let s = seasons.first(where: { $0.id == sid }) { _ = await LibraryStore.shared.setPlayed(s, true) }
                                await loadEpisodes()
                            }
                        }
                        Button("Mark Season Unwatched", systemImage: "circle") {
                            Task {
                                if let s = seasons.first(where: { $0.id == sid }) { _ = await LibraryStore.shared.setPlayed(s, false) }
                                await loadEpisodes()
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3)
                    }
                }
                .padding(.horizontal, 20)
            }
            if loadingEpisodes && episodes.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(30)
            }
            LazyVStack(spacing: 6) {
                ForEach(episodes) { ep in
                    EpisodeRow(episode: ep, play: { presenter.play(ep) }, showDetails: { episodeSheet = ep })
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: episodes.map(\.id))
    }

    // MARK: Loading

    private func load() async {
        if offline || Session.shared.client == nil { loadOffline(); return }
        guard let client = Session.shared.client else { return }
        async let full = try? client.item(series.id)
        async let s = try? client.seasons(seriesId: series.id)
        async let n = try? client.nextUp(seriesId: series.id, limit: 1)
        let (f, ss, nn) = await (full, s, n)
        if let f { series = f }
        seasons = ss ?? []
        nextUp = nn?.first
        if selectedSeason == nil || !seasons.contains(where: { $0.id == selectedSeason }) {
            selectedSeason = nextUp?.seasonId ?? seasons.first(where: { ($0.unplayedCount ?? 0) > 0 })?.id ?? seasons.first?.id
        }
        await loadEpisodes()
        if similar.isEmpty { similar = (try? await client.similar(series.id)) ?? [] }
    }

    private func refreshProgress() async {
        if offline { loadOffline(); return }
        guard let client = Session.shared.client else { return }
        nextUp = (try? await client.nextUp(seriesId: series.id, limit: 1))?.first
        await loadEpisodes()
    }

    private func loadEpisodes() async {
        if offline { loadOffline(); return }
        guard let client = Session.shared.client, let sid = selectedSeason else { return }
        loadingEpisodes = true
        let eps = (try? await client.episodes(seriesId: series.id, seasonId: sid)) ?? []
        if selectedSeason == sid { episodes = eps }
        loadingEpisodes = false
    }

    private func loadOffline() {
        if let c = OfflineCatalog.container(series.id) { series = c }
        let eps = OfflineCatalog.episodes(forSeries: series.id)
        var seen = Set<String>()
        seasons = eps.compactMap { e -> BaseItem? in
            guard let id = e.seasonId, seen.insert(id).inserted else { return nil }
            var s = BaseItem(id: id, name: e.seasonName ?? "Season \(e.parentIndexNumber ?? 0)", type: .season)
            s.indexNumber = e.parentIndexNumber
            return s
        }
        if selectedSeason == nil || !seasons.contains(where: { $0.id == selectedSeason }) { selectedSeason = seasons.first?.id }
        episodes = eps.filter { $0.seasonId == selectedSeason }
        nextUp = eps.first { !$0.isPlayed }
    }
}

/// An episode: still, title, synopsis, progress and download state.
/// An episode: thumbnail plays; title and synopsis open its details.
struct EpisodeRow: View {
    let episode: BaseItem
    let play: () -> Void
    let showDetails: () -> Void
    @Environment(\.horizontalSizeClass) private var hSize

    var body: some View {
        let width: CGFloat = hSize == .regular ? 220 : 148
        HStack(alignment: .top, spacing: 14) {
            Button(action: play) {
                ArtworkImage(episode.episodeStillURL(width: 600), placeholderIcon: "tv", maxPixel: 600)
                    .spoilerBlur(episode)
                    .frame(width: width, height: width * 9 / 16)
                    .clipped()
                    .overlay(alignment: .bottom) {
                        if let p = episode.progress { WatchProgressBar(p).padding(6) }
                    }
                    .overlay { PlayGlyph().scaleEffect(0.8).opacity(0.9) }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.cineraStroke, lineWidth: 0.5))
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Play \(episode.displayName)")

            Button(action: showDetails) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(episode.indexNumber.map { "\($0). " } ?? "")
                            .foregroundStyle(.secondary)
                        + Text(episode.displayName)
                        Spacer(minLength: 4)
                        if episode.isPlayed {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.cineraAccent).font(.footnote)
                        }
                        DownloadStateIcon(episode.id).font(.footnote)
                    }
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    Text([Fmt.runtime(episode.runtime), Fmt.airDate(episode.premiereDate)].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let o = episode.overview {
                        Text(o).font(.caption).foregroundStyle(.secondary).lineLimit(hSize == .regular ? 3 : 2)
                            .spoilerBlur(episode, text: true)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows episode details")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .contextMenu {
            Button(action: showDetails) { Label("Episode Details", systemImage: "info.circle") }
            ItemMenu(item: episode)
        }
    }
}

/// Episode details as a sheet over the show page.
struct EpisodeSheet: View {
    let episode: BaseItem
    let episodes: [BaseItem]
    let select: (BaseItem) -> Void
    @State private var full: BaseItem?
    @Environment(PlayerPresenter.self) private var presenter
    @Environment(\.dismiss) private var dismiss

    private var item: BaseItem { full?.id == episode.id ? full! : episode }
    private var index: Int? { episodes.firstIndex { $0.id == episode.id } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Button { play(item) } label: {
                        Color.clear.aspectRatio(16 / 9, contentMode: .fit)
                            .overlay { ArtworkImage(item.episodeStillURL(width: 900), placeholderIcon: "tv", maxPixel: 900).spoilerBlur(item) }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(alignment: .bottom) { if let p = item.progress { WatchProgressBar(p).padding(10) } }
                            .overlay { PlayGlyph().scaleEffect(1.3) }
                    }
                    .buttonStyle(PressScaleStyle())

                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.episodeCode ?? "").font(.caption.weight(.semibold)).foregroundStyle(Color.cineraAccent)
                        Text(item.displayName).font(.title2.weight(.bold))
                        Text([Fmt.airDate(item.premiereDate), Fmt.runtime(item.runtime), item.officialRating].compactMap { $0 }.joined(separator: "  ·  "))
                            .font(.footnote).foregroundStyle(.secondary)
                    }

                    PrimaryButton(title: item.progress != nil ? "Resume" : "Play", icon: "play.fill") {
                        play(item)
                    }
                    if let rem = Fmt.remaining(item) {
                        HStack(spacing: 10) {
                            WatchProgressBar(item.progress ?? 0)
                            Text(rem).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 18) {
                        if item.progress != nil {
                            ActionCircle(icon: "arrow.counterclockwise", label: "Restart") { play(item, from: 0) }
                        }
                        DownloadActionCircle(item: item)
                        ActionCircle(icon: item.isPlayed ? "checkmark.circle.fill" : "checkmark.circle",
                                     label: item.isPlayed ? "Watched" : "Unwatched", active: item.isPlayed) {
                            Task { if await LibraryStore.shared.setPlayed(item, !item.isPlayed) { await load() } }
                        }
                        .disabled(Connectivity.shared.isOffline)
                    }
                    .frame(maxWidth: .infinity)

                    if !item.qualityBadges.isEmpty {
                        HStack(spacing: 6) { ForEach(item.qualityBadges, id: \.self) { QualityBadge($0) } }
                    }
                    if let o = item.overview { Text(o).font(.subheadline).foregroundStyle(.secondary).spoilerBlur(item, text: true) }
                    MediaInfoList(item: item).padding(.top, 4)

                    let chapters = item.chapters ?? []
                    if chapters.count > 1 {
                        Text("Chapters").font(.headline).padding(.top, 4)
                        ForEach(Array(chapters.enumerated()), id: \.offset) { i, ch in
                            let start = Double(ch.startPositionTicks ?? 0) / 10_000_000
                            Button { play(item, from: start) } label: {
                                HStack {
                                    Text(ch.name ?? "Chapter \(i + 1)").lineLimit(1)
                                    Spacer()
                                    Text(Fmt.clock(start)).monospacedDigit().foregroundStyle(.secondary)
                                }
                                .font(.subheadline)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(20)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button { if let i = index, i > 0 { select(episodes[i - 1]) } } label: { Image(systemName: "chevron.left") }
                        .disabled((index ?? 0) == 0)
                    Button { if let i = index, i + 1 < episodes.count { select(episodes[i + 1]) } } label: { Image(systemName: "chevron.right") }
                        .disabled(index.map { $0 + 1 >= episodes.count } ?? true)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
            }
            .task(id: episode.id) { await load() }
        }
    }

    /// Closes the sheet first: the player can't present over a closing sheet.
    private func play(_ item: BaseItem, from start: TimeInterval? = nil) {
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            presenter.play(item, from: start)
        }
    }

    private func load() async {
        guard let client = Session.shared.client, !Connectivity.shared.isOffline,
              let f = try? await client.item(episode.id) else { return }
        full = f
    }
}
