import SwiftUI
import CineraCore

struct MacHomeView: View {
    @Environment(\.play) private var play
    @State private var editing = false
    @State private var syncPlay = false
    @State private var pastHero = false
    private var library: LibraryStore { LibraryStore.shared }
    private var layout: HomeLayout { HomeLayout.shared }
    private var dl: DownloadManager { DownloadManager.shared }

    private var elsewhereRow: some View {
        ElsewhereRow(cardWidth: 300) { item, start in play(item, from: start) }
            .padding(.horizontal, 20)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 34) {
                if Connectivity.shared.isOffline {
                    offline
                } else {
                    let sections = layout.sections.filter(\.enabled)
                    if sections.first?.kind != .featured { elsewhereRow }
                    ForEach(sections) { s in
                        row(s)
                        if s.kind == .featured && s.id == sections.first?.id { elsewhereRow }
                    }
                    if library.isLoading && library.homeLoadedAt == nil {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                    }
                }
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: heroFirst ? .top : [])
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 500 } action: { _, past in
            if past != pastHero { pastHero = past }
        }
        // Clear over the banner (which carries its own shade); the normal
        // background once it scrolls away, so rows aren't shaded.
        .toolbarBackgroundVisibility(heroFirst && !pastHero ? .hidden : .visible, for: .windowToolbar)
        // Fixed shade under the toolbar while any of the banner is behind it.
        .toolbarScrim(heroFirst && !pastHero)
        .navigationTitle("Home")
        .toolbar {
            ToolbarItemGroup {
                if !Connectivity.shared.isOffline {
                    Button { syncPlay = true } label: {
                        Image(systemName: SyncPlayManager.shared.isActive ? "play.rectangle.on.rectangle.fill" : "play.rectangle.on.rectangle")
                    }
                    .help("SyncPlay: watch with others on your server")
                }
                Button { editing = true } label: { Image(systemName: "slider.horizontal.3") }
                    .help("Customise Home")
            }
        }
        .sheet(isPresented: $syncPlay) { SyncPlaySheet() }
        .task { await library.loadHome() }
        .onChange(of: library.libraries.count) { _, n in
            if n > 0 && library.homeLoadedAt == nil { Task { await library.loadHome() } }
        }
        .sheet(isPresented: $editing) { MacHomeEditor() }
    }

    /// The hero runs edge-to-edge under the toolbar when it's the first row.
    private var heroFirst: Bool {
        !Connectivity.shared.isOffline && layout.sections.first(where: \.enabled)?.kind == .featured && !library.featured.isEmpty
    }

    @ViewBuilder
    private func row(_ s: HomeSection) -> some View {
        switch s.kind {
        case .featured:
            if !library.featured.isEmpty { MacHero(items: library.featured) }
        case .continueWatching: MacRail(title: s.kind.title, items: library.continueWatching, style: .landscape, playsOnClick: true)
        case .nextUp: MacRail(title: s.kind.title, items: library.nextUp, style: .landscape, playsOnClick: true)
        case .latestMovies:
            MacRail(title: s.kind.title, items: library.latestMovies, style: .poster,
                    seeAll: MacLibraryLink(title: s.kind.title, libraries: library.movieLibraries, types: [.movie], sort: .dateAdded))
        case .latestEpisodes: MacRail(title: s.kind.title, items: library.latestEpisodes, style: .landscape)
        case .watchlist: MacRail(title: s.kind.title, items: Watchlist.shared.items, style: .poster)
        case .collections:
            MacRail(title: s.kind.title, items: library.collections, style: .poster,
                    seeAll: MacLibraryLink(title: "Collections", libraries: [], types: [.boxSet]))
        case .custom:
            if let row = s.custom, ProStore.shared.isPro {
                MacRail(title: row.title, items: library.customRows[row.id] ?? [], style: .mixed)
            }
        case .playlists:
            if !library.playlists.isEmpty {
                MacRail(title: s.kind.title, items: library.playlists, style: .landscape)
            }
        case .unwatchedPicks: MacRail(title: s.kind.title, items: library.unwatchedPicks, style: .poster)
        case .favourites: MacRail(title: s.kind.title, items: library.favourites, style: .poster)
        case .downloads:
            MacRail(title: s.kind.title, items: dl.downloadedMovies.filter(\.isComplete).map(\.item) + dl.downloadedSeries, style: .poster)
                .environment(\.badgeCountsDownloads, true)
        case .library:
            if let id = s.libraryId, let lib = library.libraries.first(where: { $0.id == id }), LibraryVisibility.shared.isVisible(id) {
                MacRail(title: "Latest in \(lib.displayName)", items: library.latestByLibrary[id] ?? [], style: .poster,
                        seeAll: MacLibraryLink(title: "Latest in \(lib.displayName)", libraries: [lib], types: lib.libraryKind.itemTypes, sort: .dateAdded))
            }
        }
    }

    @ViewBuilder
    private var offline: some View {
        Text("Downloads").font(.largeTitle.bold()).padding(.horizontal, 32).padding(.top, 20)
        MacRail(title: "Continue Watching", items: dl.records.values.map(\.item).filter { $0.progress != nil }, style: .landscape, playsOnClick: true)
        MacRail(title: "Films", items: dl.downloadedMovies.filter(\.isComplete).map(\.item), style: .poster)
        MacRail(title: "TV Shows", items: dl.downloadedSeries, style: .poster)
    }
}

/// Horizontal rail with paging arrows (pointer users don't swipe).
struct MacRail: View {
    /// `mixed`: episodes as stills (spoiler hiding applies), the rest as posters.
    enum Style { case poster, landscape, mixed }
    let title: String
    let items: [BaseItem]
    let style: Style
    var playsOnClick = false
    var seeAll: MacLibraryLink? = nil

    @Environment(\.play) private var play
    @State private var position = ScrollPosition(idType: String.self)
    @State private var hovering = false
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    if let seeAll {
                        NavigationLink(value: seeAll) {
                            HStack(spacing: 5) {
                                Text(title).sectionTitleStyle()
                                Image(systemName: "chevron.right").font(.callout.weight(.bold)).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text(title).sectionTitleStyle()
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        pageButton("chevron.left", by: -1)
                        pageButton("chevron.right", by: 1)
                    }
                    .opacity(hovering ? 1 : 0)
                }
                .padding(.horizontal, 32)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(items) { item in card(item).id(item.id) }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 32)
                    .padding(.vertical, 8)
                }
                .scrollPosition($position)
                .scrollClipDisabled()
            }
            // Whole row area counts (gaps and the header too), so the arrows
            // stay while the pointer moves from the cards up to them. Hiding
            // waits a moment so a quick pass over a gap doesn't flicker them.
            .contentShape(Rectangle())
            .onHover { h in
                hideTask?.cancel()
                if h {
                    withAnimation(.easeOut(duration: 0.2)) { hovering = true }
                } else {
                    hideTask = Task {
                        try? await Task.sleep(for: .milliseconds(600))
                        guard !Task.isCancelled else { return }
                        withAnimation(.easeOut(duration: 0.25)) { hovering = false }
                    }
                }
            }
        }
    }

    private func pageButton(_ icon: String, by step: Int) -> some View {
        Button {
            let perPage = style == .poster ? 6 : 4
            let current = items.firstIndex { $0.id == position.viewID(type: String.self) } ?? 0
            let target = min(max(current + step * perPage, 0), items.count - 1)
            withAnimation(.smooth) { position.scrollTo(id: items[target].id, anchor: .leading) }
        } label: {
            Image(systemName: icon).font(.callout.weight(.semibold)).frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .cineraGlass(in: Circle(), interactive: true)
    }

    @ViewBuilder
    private func card(_ item: BaseItem) -> some View {
        Group {
            if playsOnClick {
                // Artwork plays; the title opens the episode or film page.
                VStack(alignment: .leading, spacing: 6) {
                    Button { play(item) } label: {
                        LandscapeCard(item, width: 300, showsCaption: false).overlay { MacPlayGlyph() }
                    }
                    .help("Play")
                    NavigationLink(value: item) { MacCaptionLink(item: item, width: 300) }
                        .help(item.isEpisode ? "Go to Episode" : "Go to Details")
                }
            } else {
                NavigationLink(value: item) {
                    switch style {
                    case .poster: PosterCard(item, width: 160)
                    case .landscape: LandscapeCard(item, width: 300)
                    case .mixed:
                        if item.isEpisode { LandscapeCard(item, width: 300) } else { PosterCard(item, width: 160) }
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .hoverLift()
        .contextMenu { MacItemMenu(item: item) }
    }
}

struct MacPlayGlyph: View {
    @State private var hover = false
    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 46, height: 46)
            .cineraGlass(in: Circle())
            .opacity(hover ? 1 : 0.85)
            .onHover { hover = $0 }
    }
}

struct MacHero: View {
    let items: [BaseItem]
    @Environment(\.play) private var play
    @State private var index = 0
    @State private var timer = Timer.publish(every: 9, on: .main, in: .common).autoconnect()
    @State private var hovering = false

    var body: some View {
        let item = items[min(index, items.count - 1)]
        ZStack(alignment: .bottomLeading) {
            HeroBackdrop(item.imageURL(.backdrop, width: 2400), fadeStart: 0.68, topShade: false)
                .frame(height: 560)
                .id(item.id)
                .transition(.opacity)
            VStack(alignment: .leading, spacing: 14) {
                TitleLogo(item: item, maxWidth: 420, maxHeight: 130, alignment: .leading)
                Text(item.isEpisode ? "New Episode · \(item.episodeCode ?? "")" : Fmt.metaLine(item))
                    .font(.callout.weight(.medium)).foregroundStyle(.white.opacity(0.75))
                if let o = item.overview {
                    Text(o).font(.callout).foregroundStyle(.white.opacity(0.75)).lineLimit(3).frame(maxWidth: 520, alignment: .leading)
                }
                HStack(spacing: 12) {
                    Button { play(item) } label: {
                        Label(item.progress != nil ? "Resume" : "Play", systemImage: "play.fill")
                            .font(.headline).foregroundStyle(.black)
                            .padding(.horizontal, 24).frame(height: 40)
                            .background(.white, in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                    NavigationLink(value: heroTarget(item)) {
                        Label("Details", systemImage: "info.circle")
                            .font(.headline).padding(.horizontal, 20).frame(height: 40)
                            .cineraGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(PressScaleStyle())
                }
            }
            .padding(.horizontal, 40)
            .padding(.bottom, 96)
            .environment(\.colorScheme, .dark)

            HStack(spacing: 6) {
                ForEach(items.indices, id: \.self) { i in
                    Capsule().fill(i == index ? Color.white : .white.opacity(0.35))
                        .frame(width: i == index ? 20 : 7, height: 7)
                        .onTapGesture { withAnimation(.easeInOut(duration: 0.6)) { index = i } }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 40)
            .padding(.bottom, 100)
        }
        .frame(height: 560)
        .onHover { hovering = $0 }
        .onReceive(timer) { _ in
            guard !hovering, !DisplayPreferences.shared.motionReduced else { return }
            withAnimation(.easeInOut(duration: 0.8)) { index = (index + 1) % items.count }
        }
    }

    private func heroTarget(_ item: BaseItem) -> BaseItem {
        if item.isEpisode, let sid = item.seriesId { return BaseItem(id: sid, name: item.seriesName, type: .series) }
        return item
    }
}

struct MacHomeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var editingRow: CustomRow?
    @State private var paywall = false
    var body: some View {
        @Bindable var layout = HomeLayout.shared
        VStack(alignment: .leading, spacing: 0) {
            Text("Customise Home").font(.title2.bold()).padding(20)
            List {
                ForEach($layout.sections) { $s in
                    HStack(spacing: 12) {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        Image(systemName: s.kind.icon).foregroundStyle(s.enabled ? Color.cineraAccent : .secondary).frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.editorTitle)
                            Text(s.editorDetail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let c = s.custom {
                            Button { editingRow = c } label: { Image(systemName: "pencil") }.buttonStyle(.borderless)
                            Button { layout.remove(s.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                        }
                        Toggle("", isOn: $s.enabled).toggleStyle(.switch).labelsHidden()
                    }
                    .padding(.vertical, 4)
                }
                .onMove { layout.move(from: $0, to: $1) }
            }
            .frame(minHeight: 420)
            HStack {
                Button("Reset to Default") { layout.reset(); layout.syncLibraries(LibraryStore.shared.libraries) }
                Button {
                    if ProStore.shared.isPro { editingRow = CustomRow(title: "My Row") } else { paywall = true }
                } label: { HStack { Text("Add Custom Row…"); if !ProStore.shared.isPro { ProBadge() } } }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 560)
        .sheet(item: $editingRow) { row in
            MacCustomRowEditor(row: row) { saved in
                if HomeLayout.shared.sections.contains(where: { $0.custom?.id == saved.id }) { HomeLayout.shared.updateCustom(saved) }
                else { HomeLayout.shared.addCustom(saved) }
                Task { await LibraryStore.shared.loadCustomRows() }
            }
        }
        .sheet(isPresented: $paywall) { MacPaywall() }
    }

    private func title(_ s: HomeSection) -> String {
        if let c = s.custom { return c.title }
        if s.kind == .library, let id = s.libraryId {
            return "Latest in " + (LibraryStore.shared.libraries.first { $0.id == id }?.displayName ?? "Library")
        }
        return s.kind.title
    }
}

struct MacItemMenu: View {
    let item: BaseItem
    @Environment(\.play) private var play
    var body: some View {
        if item.isPlayable {
            Button(item.progress != nil ? "Resume" : "Play") { play(item) }
            if item.progress != nil { Button("Play from Beginning") { play(item, from: 0) } }
            Divider()
        }
        if item.isEpisode, let sid = item.seriesId {
            NavigationLink("Go to Show", value: BaseItem(id: sid, name: item.seriesName, type: .series))
        }
        if !Connectivity.shared.isOffline {
            Button(item.isPlayed ? "Mark as Unwatched" : "Mark as Watched") {
                Task { _ = await LibraryStore.shared.setPlayed(item, !item.isPlayed) }
            }
            Button(item.isFavorite ? "Remove from Favourites" : "Add to Favourites") {
                Task { _ = await LibraryStore.shared.toggleFavourite(item) }
            }
            if item.isPlayable || item.isSeries || item.isSeason {
                AddToPlaylistMenu(items: [item])
            }
        }
        if item.isPlayable {
            Divider()
            if DownloadManager.shared.record(for: item.id) != nil {
                Button("Remove Download", role: .destructive) { DownloadManager.shared.delete(item.id) }
            } else if !Connectivity.shared.isOffline {
                Menu("Download") {
                    ForEach(DownloadQuality.allCases) { q in
                        Button(q.label) { DownloadManager.shared.download(item, quality: q) }
                    }
                }
            }
        }
    }
}

struct MacCustomRowEditor: View {
    @State var row: CustomRow
    let save: (CustomRow) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var genres: [String] = []
    @State private var playlists: [BaseItem] = []
    private let decades = [2020, 2010, 2000, 1990, 1980, 1970, 1960, 1950]

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Title", text: $row.title)
                Picker("Source", selection: $row.playlistId) {
                    Text("Filters").tag(String?.none)
                    ForEach(playlists) { Text("Playlist: \($0.displayName)").tag(String?.some($0.id)) }
                }
                if row.playlistId != nil {
                    Toggle("Only Unwatched", isOn: Binding(get: { row.watch == .unwatched },
                                                           set: { row.watch = $0 ? .unwatched : .all }))
                }
                Toggle("Films", isOn: $row.showsFilms)
                Toggle("TV Shows", isOn: $row.showsShows)
                Picker("Library", selection: $row.libraryId) {
                    Text("All Libraries").tag(String?.none)
                    ForEach(LibraryStore.shared.visibleLibraries) { Text($0.displayName).tag(String?.some($0.id)) }
                }
                Picker("Show", selection: $row.watch) { ForEach(WatchFilter.allCases) { Text($0.label).tag($0) } }
                Picker("Genre", selection: $row.genre) {
                    Text("Any").tag(String?.none)
                    ForEach(genres, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                Picker("Decade", selection: $row.decade) {
                    Text("Any").tag(Int?.none)
                    ForEach(decades, id: \.self) { Text("\(String($0))s").tag(Int?.some($0)) }
                }
                Picker("Resolution", selection: $row.resolution) { ForEach(ResolutionFilter.allCases) { Text($0.label).tag($0) } }
                Picker("Order", selection: $row.sort) { ForEach(SortOrder.allCases) { Text($0.label).tag($0) } }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save(row); dismiss() }.keyboardShortcut(.defaultAction)
                    .disabled(row.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(16)
        }
        .frame(width: 440, height: 520)
        .task {
            genres = await Session.shared.client?.allGenres(parentId: row.libraryId, types: row.types) ?? []
            playlists = (try? await Session.shared.client?.playlists()) ?? []
        }
    }
}

/// Card caption that underlines on hover, so it reads as a link.
struct MacCaptionLink: View {
    let item: BaseItem
    let width: CGFloat
    @State private var hover = false
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(Fmt.title(item)).font(.subheadline.weight(.semibold)).lineLimit(1)
                .underline(hover)
            if let sub = Fmt.subtitle(item), !sub.isEmpty {
                Text(sub).font(.caption).foregroundStyle(hover ? .primary : .secondary).lineLimit(1)
            }
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { h in
            hover = h
            if h { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
    }
}
