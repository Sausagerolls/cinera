import SwiftUI
import CineraCore

struct MacLibraryView: View {
    let title: String
    let libraries: [BaseItem]
    let types: [ItemKind]
    @State private var browser: LibraryBrowser
    @AppStorage("mac.gridSize") private var gridSize: Double = 170
    @State private var viewport: CGSize = .zero
    @AppStorage("mac.listMode") private var listMode = false
    @State private var scrollProxy: ScrollViewProxy?
    private let decades = [2020, 2010, 2000, 1990, 1980, 1970, 1960, 1950]

    init(title: String, libraries: [BaseItem], types: [ItemKind], sort: CineraCore.SortOrder? = nil) {
        self.title = title
        self.libraries = libraries
        self.types = types
        _browser = State(initialValue: LibraryBrowser(libraryIds: libraries.map(\.id), types: types, presetSort: sort))
    }

    var body: some View {
        @Bindable var browser = browser
        ScrollViewReader { proxy in
        ScrollView {
            if listMode {
                LazyVStack(spacing: 0) {
                    ForEach(browser.items) { item in
                        NavigationLink(value: item) { MacListRow(item: item) }
                            .buttonStyle(.plain)
                            .contextMenu { MacItemMenu(item: item) }
                            .onAppear { browser.loadMoreIfNeeded(current: item) }
                        Divider().opacity(0.4)
                    }
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 16)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: gridSize, maximum: gridSize + 40), spacing: 22, alignment: .top)], spacing: 26) {
                    ForEach(browser.items) { item in
                        GeometryReader { g in
                            NavigationLink(value: item) { PosterCard(item, width: g.size.width) }
                                .buttonStyle(.plain)
                                .hoverLift(1.03)
                                .contextMenu { MacItemMenu(item: item) }
                        }
                        .aspectRatio(2 / 3.45, contentMode: .fit)
                        .onAppear { browser.loadMoreIfNeeded(current: item) }
                    }
                }
                .padding(32)
                .padding(.trailing, 14)
                if browser.isLoading { ProgressView().padding() }
                else if browser.items.isEmpty {
                    ContentUnavailableView("Nothing Found", systemImage: "line.3.horizontal.decrease.circle").padding(.top, 80)
                }
            }
        }
        .onAppear { scrollProxy = proxy }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewport = $0 }
        .overlay(alignment: .trailing) {
            if let proxy = scrollProxy, browser.sort == .title && browser.ascending && !types.contains(.boxSet),
               browser.letters.count > 1,
               ScrubberRule.needed(total: browser.total, viewport: viewport, itemWidth: gridSize, spacing: 22) {
                AlphabetScrubber(letters: browser.letters) { letter in
                    browser.jump(to: letter) { id in withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .top) } }
                }
                .padding(.vertical, 24)
                .padding(.trailing, 6)
            }
        }
        .navigationTitle(title)
        .navigationSubtitle(browser.total > 0 ? "\(browser.total) titles" : "")
        .toolbar {
            ToolbarItemGroup {
                if !browser.genres.isEmpty {
                    Picker("Genre", selection: $browser.genre) {
                        Text("All Genres").tag(String?.none)
                        Divider()
                        ForEach(browser.genres, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    .frame(width: 150)
                }
                Menu {
                    Picker("Show", selection: $browser.filter) { ForEach(WatchFilter.allCases) { Text($0.label).tag($0) } }
                    Picker("Decade", selection: $browser.decade) {
                        Text("Any Decade").tag(Int?.none)
                        ForEach(decades, id: \.self) { Text("\(String($0))s").tag(Int?.some($0)) }
                    }
                    Picker("Resolution", selection: $browser.resolution) { ForEach(ResolutionFilter.allCases) { Text($0.label).tag($0) } }
                    if !browser.ratings.isEmpty {
                        Picker("Age Rating", selection: $browser.rating) {
                            Text("Any Rating").tag(String?.none)
                            ForEach(browser.ratings, id: \.self) { Text($0).tag(String?.some($0)) }
                        }
                    }
                    if browser.activeFilterCount > 0 { Divider(); Button("Clear Filters") { browser.clearFilters() } }
                } label: {
                    Label("Filter", systemImage: browser.activeFilterCount > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                Picker("View", selection: $listMode) {
                    Image(systemName: "square.grid.2x2").tag(false)
                    Image(systemName: "list.bullet").tag(true)
                }
                .pickerStyle(.segmented)
                Menu {
                    Picker("Sort By", selection: $browser.sort) {
                        ForEach(SortOrder.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                    Picker("Order", selection: $browser.ascending) {
                        Text("Ascending").tag(true)
                        Text("Descending").tag(false)
                    }
                    .pickerStyle(.inline)
                } label: { Label("Sort", systemImage: "arrow.up.arrow.down") }
                Slider(value: $gridSize, in: 120...260).frame(width: 90).help("Poster size")
            }
        }
        .task { await browser.loadIfNeeded() }
        .onChange(of: Connectivity.shared.isOffline) { _, _ in browser.reload() }
        // Offline lists come from downloads: follow removals straight away.
        .onChange(of: DownloadManager.shared.records.count) { _, _ in if Connectivity.shared.isOffline { browser.reload() } }
    }


}

struct MacListRow: View {
    let item: BaseItem
    @State private var hover = false
    var body: some View {
        HStack(spacing: 14) {
            ArtworkImage(item.imageURL(.primary, width: 200), placeholderIcon: item.isSeries ? "tv" : "film", maxPixel: 200)
                .frame(width: 40, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayName).font(.headline).lineLimit(1)
                Text(Fmt.metaLine(item)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let r = item.communityRating {
                Label(String(format: "%.1f", r), systemImage: "star.fill").font(.callout).foregroundStyle(Color.cineraAccent)
            }
            if let p = item.progress { WatchProgressBar(p).frame(width: 60) }
            CornerBadge(item)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(hover ? Color.white.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

struct MacSearchView: View {
    let query: String
    var setQuery: (String) -> Void = { _ in }
    @State private var results: [BaseItem] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                section("Films", results.filter(\.isMovie))
                section("TV Shows", results.filter(\.isSeries))
                let eps = results.filter(\.isEpisode)
                if !eps.isEmpty {
                    Text("Episodes").sectionTitleStyle()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 20, alignment: .top)], spacing: 20) {
                        ForEach(eps) { e in
                            NavigationLink(value: e) { LandscapeCard(e, width: 260) }.buttonStyle(.plain).hoverLift()
                        }
                    }
                }
                if query.isEmpty, !SearchHistory.items.isEmpty {
                    Text("Recent Searches").sectionTitleStyle()
                    ForEach(SearchHistory.items, id: \.self) { term in
                        Button { setQuery(term) } label: { Label(term, systemImage: "clock.arrow.circlepath") }
                            .buttonStyle(.link)
                    }
                }
                if results.isEmpty && query.count >= 2 {
                    ContentUnavailableView.search(text: query).padding(.top, 80)
                }
            }
            .padding(32)
        }
        .navigationTitle("Search")
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else { results = []; return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            if Connectivity.shared.isOffline {
                let all = DownloadManager.shared.records.values.map(\.item) + DownloadManager.shared.downloadedSeries
                results = all.filter { ($0.name ?? "").localizedCaseInsensitiveContains(q) }
            } else {
                results = (try? await Session.shared.client?.search(q)) ?? []
            }
            if !results.isEmpty { SearchHistory.add(q) }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [BaseItem]) -> some View {
        if !items.isEmpty {
            Text(title).sectionTitleStyle()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 20, alignment: .top)], spacing: 22) {
                ForEach(items) { item in
                    NavigationLink(value: item) { PosterCard(item, width: 150) }.buttonStyle(.plain).hoverLift()
                        .contextMenu { MacItemMenu(item: item) }
                }
            }
        }
    }
}

struct MacWatchlistView: View {
    var body: some View {
        let items = Watchlist.shared.items
        ScrollView {
            if items.isEmpty && Watchlist.shared.loaded {
                ContentUnavailableView("Your Watchlist Is Empty", systemImage: "bookmark",
                                       description: Text("Use the bookmark button on any film or show to save it for later."))
                    .padding(.top, 100)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 22, alignment: .top)], spacing: 26) {
                ForEach(items) { item in
                    NavigationLink(value: item) { PosterCard(item, width: 160) }
                        .buttonStyle(.plain).hoverLift(1.03)
                        .contextMenu {
                            MacItemMenu(item: item)
                            Button("Remove from Watchlist") { Task { await Watchlist.shared.toggle(item) } }
                        }
                }
            }
            .padding(32)
        }
        .navigationTitle("Watchlist")
        .task { await Watchlist.shared.load() }
    }
}
