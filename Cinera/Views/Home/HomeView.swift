import SwiftUI
import CineraCore

struct HomeView: View {
    @Environment(PlayerPresenter.self) private var presenter
    @Environment(\.zoomNamespace) private var zoom
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var editing = false
    @State private var syncPlay = false
    @State private var switchingUser = false

    private var library: LibraryStore { LibraryStore.shared }
    private var layout: HomeLayout { HomeLayout.shared }
    private var downloads: DownloadManager { DownloadManager.shared }
    private var offline: Bool { Connectivity.shared.isOffline }

    private var posterWidth: CGFloat { hSize == .regular ? 160 : 124 }
    private var landscapeWidth: CGFloat { hSize == .regular ? 340 : 272 }

    private var elsewhereRow: some View {
        ElsewhereRow(cardWidth: landscapeWidth) { item, start in presenter.play(item, from: start) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                if offline {
                    offlineContent
                } else {
                    let sections = layout.sections.filter(\.enabled)
                    if sections.first?.kind != .featured { elsewhereRow }
                    ForEach(sections) { section in
                        row(section)
                        if section.kind == .featured && section.id == sections.first?.id { elsewhereRow }
                    }
                    if library.isLoading && library.homeLoadedAt == nil {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                    } else if isEmpty {
                        ContentUnavailableView("Nothing Here Yet", systemImage: "film.stack",
                                               description: Text("Add films and shows to your Jellyfin libraries, or turn on more rows with Edit."))
                            .padding(.top, 60)
                    }
                }
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: hasHero ? .top : [])
        .navigationTitle(hasHero ? "" : "Home")
        .toolbar {
            if !Connectivity.shared.isOffline {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { syncPlay = true } label: {
                        Image(systemName: SyncPlayManager.shared.isActive ? "play.rectangle.on.rectangle.fill" : "play.rectangle.on.rectangle")
                    }
                    .accessibilityLabel("SyncPlay: watch with others")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { editing = true } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Customise Home")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { switchingUser = true } label: {
                    UserAvatar(Session.shared.current, size: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Switch user, signed in as \(Session.shared.userName ?? "")")
            }
        }
        .sheet(isPresented: $switchingUser) { AccountSwitcherSheet() }
        #if DEBUG
        .task { if UserDefaults.standard.bool(forKey: "shotSwitcher") { try? await Task.sleep(for: .seconds(3)); switchingUser = true } }
        #endif
        .sheet(isPresented: $syncPlay) { SyncPlaySheet() }
        .toolbarBackground(.hidden, for: .navigationBar)
        .refreshable { await library.loadHome(force: true) }
        .task { await library.loadHome() }
        .onChange(of: library.libraries.count) { _, n in
            if n > 0 && library.homeLoadedAt == nil { Task { await library.loadHome() } }
        }
        .onChange(of: presenter.request == nil) { _, closed in
            if closed { Task { await library.loadHome(force: true) } }
        }
        .sheet(isPresented: $editing) { HomeEditView() }
    }

    private var hasHero: Bool {
        !offline && layout.sections.first(where: \.enabled)?.kind == .featured && !library.featured.isEmpty
    }

    private var isEmpty: Bool {
        library.homeLoadedAt != nil && library.featured.isEmpty && library.continueWatching.isEmpty
            && library.nextUp.isEmpty && library.latestMovies.isEmpty && library.latestEpisodes.isEmpty
    }

    @ViewBuilder
    private func row(_ section: HomeSection) -> some View {
        switch section.kind {
        case .featured:
            if !library.featured.isEmpty {
                HeroCarousel(items: library.featured)
            }
        case .continueWatching:
            landscapeRail(section.kind.title, library.continueWatching, playsOnTap: true)
        case .nextUp:
            landscapeRail(section.kind.title, library.nextUp, playsOnTap: true)
        case .latestMovies:
            posterRail(section.kind.title, library.latestMovies,
                       seeAll: LibraryLink(title: section.kind.title, libraries: library.movieLibraries, types: [.movie], sort: .dateAdded))
        case .latestEpisodes:
            landscapeRail(section.kind.title, library.latestEpisodes, playsOnTap: false)
        case .watchlist:
            posterRail(section.kind.title, Watchlist.shared.items)
        case .collections:
            posterRail(section.kind.title, library.collections,
                       seeAll: LibraryLink(title: "Collections", libraries: [], types: [.boxSet]))
        case .unwatchedPicks:
            posterRail(section.kind.title, library.unwatchedPicks)
        case .playlists:
            if !library.playlists.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    RailHeader(title: section.kind.title, seeAll: nil)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(library.playlists) { p in
                                NavigationLink(value: p) { PlaylistCard(playlist: p, width: landscapeWidth) }
                                    .buttonStyle(PressScaleStyle())
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .scrollClipDisabled()
                }
            }
        case .custom:
            if let row = section.custom, ProStore.shared.isPro {
                posterRail(row.title, library.customRows[row.id] ?? [], episodesLandscape: true)
            }
        case .favourites:
            posterRail(section.kind.title, library.favourites)
        case .downloads:
            let items = downloads.downloadedMovies.filter(\.isComplete).map(\.item) + downloads.downloadedSeries
            posterRail(section.kind.title, Array(items.prefix(20)))
                .environment(\.badgeCountsDownloads, true)
        case .library:
            if let id = section.libraryId, let lib = library.libraries.first(where: { $0.id == id }),
               LibraryVisibility.shared.isVisible(id) {
                posterRail("Latest in \(lib.displayName)", library.latestByLibrary[id] ?? [],
                           seeAll: LibraryLink(title: "Latest in \(lib.displayName)", libraries: [lib], types: lib.libraryKind.itemTypes, sort: .dateAdded))
            }
        }
    }

    @ViewBuilder
    private var offlineContent: some View {
        let movies = OfflineCatalog.movies
        let shows = OfflineCatalog.series
        let inProgress = downloads.records.values.map(\.item).filter { $0.progress != nil }
        Text("Downloads").font(.largeTitle.bold()).padding(.horizontal, 20).padding(.top, 8)
        if movies.isEmpty && shows.isEmpty {
            ContentUnavailableView("You're Offline", systemImage: "wifi.slash",
                                   description: Text("Download films and shows while connected to watch them anywhere."))
                .padding(.top, 60)
        }
        landscapeRail("Continue Watching", inProgress, playsOnTap: true)
        posterRail("Films", movies)
        posterRail("TV Shows", shows)
    }

    @ViewBuilder
    /// `episodesLandscape`: episodes show as stills (with spoiler hiding),
    /// everything else as posters (custom rows mix both).
    private func posterRail(_ title: String, _ items: [BaseItem], seeAll: LibraryLink? = nil,
                            episodesLandscape: Bool = false) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                RailHeader(title: title, seeAll: seeAll)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { item in
                            NavigationLink(value: item) {
                                if episodesLandscape && item.isEpisode {
                                    LandscapeCard(item, width: landscapeWidth).zoomSource(item.id, zoom)
                                } else {
                                    PosterCard(item, width: posterWidth)
                                        .zoomSource(item.id, zoom)
                                }
                            }
                            .buttonStyle(PressScaleStyle())
                            .contextMenu { ItemMenu(item: item) }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 4)
                }
                .scrollClipDisabled()
            }
        }
    }

    @ViewBuilder
    private func landscapeRail(_ title: String, _ items: [BaseItem], playsOnTap: Bool) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                RailHeader(title: title, seeAll: nil)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { item in
                            Group {
                                if playsOnTap {
                                    // Thumbnail plays; the title opens the episode or film.
                                    VStack(alignment: .leading, spacing: 6) {
                                        Button { presenter.play(item) } label: {
                                            LandscapeCard(item, width: landscapeWidth, showsCaption: false)
                                                .overlay(alignment: .center) { PlayGlyph() }
                                        }
                                        NavigationLink(value: item) {
                                            LandscapeCardCaption(item, width: landscapeWidth)
                                        }
                                    }
                                } else {
                                    NavigationLink(value: item) {
                                        LandscapeCard(item, width: landscapeWidth).zoomSource(item.id, zoom)
                                    }
                                }
                            }
                            .buttonStyle(PressScaleStyle())
                            .contextMenu { ItemMenu(item: item) }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 4)
                }
                .scrollClipDisabled()
            }
        }
    }
}

struct RailHeader: View {
    let title: String
    let seeAll: LibraryLink?

    var body: some View {
        HStack {
            if let seeAll {
                NavigationLink(value: seeAll) {
                    HStack(spacing: 5) {
                        Text(title).sectionTitleStyle()
                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            } else {
                Text(title).sectionTitleStyle()
            }
            Spacer()
        }
        .padding(.horizontal, 20)
    }
}

/// Small translucent play button drawn over playable cards.
struct PlayGlyph: View {
    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .cineraGlass(in: Circle())
            .opacity(0.95)
    }
}

// MARK: - Hero

struct HeroCarousel: View {
    let items: [BaseItem]
    @Environment(PlayerPresenter.self) private var presenter
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var index = 0
    @State private var timer = Timer.publish(every: 8, on: .main, in: .common).autoconnect()

    var body: some View {
        let height: CGFloat = hSize == .regular ? 560 : 520
        TabView(selection: $index) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                HeroPage(item: item)
                    .tag(i)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(height: height)
        .overlay(alignment: .bottom) {
            HStack(spacing: 6) {
                ForEach(items.indices, id: \.self) { i in
                    Capsule()
                        .fill(i == index ? Color.white : Color.white.opacity(0.35))
                        .frame(width: i == index ? 18 : 6, height: 6)
                }
            }
            .animation(.spring(duration: 0.3), value: index)
            .padding(.bottom, 6)
        }
        .onReceive(timer) { _ in
            guard !DisplayPreferences.shared.motionReduced else { return }
            withAnimation(.easeInOut(duration: 0.6)) { index = (index + 1) % max(items.count, 1) }
        }
    }
}

private struct HeroPage: View {
    let item: BaseItem
    @Environment(PlayerPresenter.self) private var presenter
    @Environment(\.horizontalSizeClass) private var hSize

    /// Episodes link to their show.
    private var target: BaseItem {
        if item.isEpisode, let sid = item.seriesId {
            var s = BaseItem(id: sid, name: item.seriesName, type: .series)
            s.imageTags = item.seriesPrimaryImageTag.map { ["Primary": $0] }
            return s
        }
        return item
    }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .bottomLeading) {
                HeroBackdrop(item.imageURL(.backdrop, width: 1920), fadeStart: 0.8)
                    .frame(width: g.size.width, height: g.size.height)
                // Phones centre the text: shade the bottom middle too.
                LinearGradient(stops: [.init(color: .clear, location: 0.4),
                                       .init(color: Color.cineraHeroShade.opacity(0.45), location: 0.75),
                                       .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)

                VStack(alignment: hSize == .regular ? .leading : .center, spacing: 12) {
                    TitleLogo(item: item, maxWidth: hSize == .regular ? 380 : 260, maxHeight: 110)
                    Text(item.isEpisode ? "New Episode · \(item.episodeCode ?? "")" : Fmt.metaLine(item))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.75))
                    HStack(spacing: 12) {
                        Button { presenter.play(item) } label: {
                            Label(item.progress != nil ? "Resume" : "Play", systemImage: "play.fill")
                                .font(.headline)
                                .foregroundStyle(.black)
                                .padding(.horizontal, 26)
                                .frame(height: 46)
                                .background(.white, in: Capsule())
                        }
                        .buttonStyle(PressScaleStyle())
                        NavigationLink(value: target) {
                            Label("Details", systemImage: "info.circle")
                                .font(.headline)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 20)
                                .frame(height: 46)
                                .cineraGlass(in: Capsule(), interactive: true)
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
                .frame(maxWidth: .infinity, alignment: hSize == .regular ? .leading : .center)
                .padding(.horizontal, hSize == .regular ? 40 : 20)
                .padding(.bottom, 64)
                .environment(\.colorScheme, .dark)
            }
        }
    }
}

