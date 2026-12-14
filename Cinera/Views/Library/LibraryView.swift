import SwiftUI
import CineraCore

/// A poster grid for films, shows or one library, with sort, filter and genre.
struct LibraryView: View {
    let title: String
    let libraries: [BaseItem]
    let types: [ItemKind]

    @State private var browser: LibraryBrowser
    @Environment(\.zoomNamespace) private var zoom
    @Environment(\.horizontalSizeClass) private var hSize
    @AppStorage("lib.listMode") private var listMode = false
    @State private var showFilters = false

    private let presetSort: CineraCore.SortOrder?

    init(title: String, libraries: [BaseItem], types: [ItemKind], sort: CineraCore.SortOrder? = nil) {
        self.title = title
        self.libraries = libraries
        self.types = types
        self.presetSort = sort
        _browser = State(initialValue: LibraryBrowser(libraryIds: libraries.map(\.id), types: types, presetSort: sort))
    }

    /// Films or TV pages get Collections and Playlists buttons (not the
    /// "Latest" pages opened from Home rows).
    private var groupingKind: ItemKind? {
        guard presetSort == nil else { return nil }
        return types == [.movie] ? .movie : types == [.series] ? .series : nil
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: hSize == .regular ? 150 : 104, maximum: 200), spacing: 14, alignment: .top)]
    }

    var body: some View {
        Group {
            if libraries.isEmpty && !Connectivity.shared.isOffline && !types.contains(.boxSet) && LibraryStore.shared.libraries.isEmpty == false {
                ContentUnavailableView("No \(title)", systemImage: types.contains(.series) ? "tv" : "film",
                                       description: Text("There's no library of this kind on your server, or it's hidden."))
            } else {
                grid
            }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { withAnimation { listMode.toggle() } } label: {
                    Image(systemName: listMode ? "square.grid.2x2" : "list.bullet")
                }
                .accessibilityLabel(listMode ? "Grid View" : "List View")
                Button { showFilters = true } label: {
                    Image(systemName: browser.activeFilterCount > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel("Filters")
                sortMenu
            }
        }
        .sheet(isPresented: $showFilters) { LibraryFilterSheet(browser: browser).presentationDetents([.medium, .large]) }

        .task(id: libraries.map(\.id)) { await browser.loadIfNeeded() }
        .task { if groupingKind != nil { await LibraryStore.shared.loadGroupings() } }
        .onChange(of: Connectivity.shared.isOffline) { _, _ in browser.reload() }
        // Offline lists come from downloads: follow removals straight away.
        .onChange(of: DownloadManager.shared.records.count) { _, _ in if Connectivity.shared.isOffline { browser.reload() } }
    }

    @State private var viewport: CGSize = .zero

    private var showsScrubber: Bool {
        browser.sort == .title && browser.ascending && !types.contains(.boxSet) && browser.letters.count > 1
            && ScrubberRule.needed(total: browser.total, viewport: viewport,
                                   itemWidth: hSize == .regular ? 150 : 104, spacing: 14)
    }

    private var grid: some View {
        ScrollViewReader { proxy in
        ScrollView {
            if let kind = groupingKind, !Connectivity.shared.isOffline {
                // Only collections and playlists holding this page's kind,
                // and each button only when there are some.
                let store = LibraryStore.shared
                let cols = store.collections(containing: kind) ?? []
                let lists = store.playlists(containing: kind) ?? []
                if !cols.isEmpty || !lists.isEmpty {
                    HStack(spacing: 12) {
                        if !cols.isEmpty {
                            NavigationLink(value: KindGroupRoute(kind: kind, playlists: false)) {
                                LinkTile(title: "Collections", icon: "square.stack.fill")
                            }
                        }
                        if !lists.isEmpty {
                            NavigationLink(value: KindGroupRoute(kind: kind, playlists: true)) {
                                LinkTile(title: "Playlists", icon: "music.note.list")
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                }
            }
            if !browser.genres.isEmpty {
                genreBar
            }
            if listMode {
                LazyVStack(spacing: 2) {
                    ForEach(browser.items) { item in
                        NavigationLink(value: item) { LibraryListRow(item: item) }
                            .buttonStyle(.plain)
                            .contextMenu { ItemMenu(item: item) }
                            .onAppear { browser.loadMoreIfNeeded(current: item) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.trailing, 14)
            } else {
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(browser.items) { item in
                        GeometryReader { g in
                            NavigationLink(value: item) {
                                PosterCard(item, width: g.size.width)
                                    .zoomSource(item.id, zoom)
                            }
                            .buttonStyle(PressScaleStyle())
                            .contextMenu { ItemMenu(item: item) }
                        }
                        .aspectRatio(2 / 3.5, contentMode: .fit)
                        .onAppear { browser.loadMoreIfNeeded(current: item) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.trailing, 10)
                .padding(.top, 8)
            }
            if browser.isLoading {
                ProgressView().padding(30)
            } else if browser.items.isEmpty {
                ContentUnavailableView(Connectivity.shared.isOffline ? "Nothing Downloaded" : "Nothing Found",
                                       systemImage: Connectivity.shared.isOffline ? "arrow.down.circle" : "line.3.horizontal.decrease.circle",
                                       description: Text(Connectivity.shared.isOffline ? "Download \(title.lowercased()) to watch them here offline." : "Try a different filter."))
                    .padding(.top, 60)
            } else {
                Text("\(browser.total) titles")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(30)
            }
        }
        .refreshable { browser.reload() }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewport = $0 }
        .overlay(alignment: .trailing) {
            if showsScrubber {
                AlphabetScrubber(letters: browser.letters) { letter in
                    browser.jump(to: letter) { id in withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(id, anchor: .top) } }
                }
                .padding(.vertical, 12)
                .padding(.trailing, 2)
            }
        }
        }
    }

    private var genreBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Chip(title: "All", selected: browser.genre == nil) { browser.genre = nil }
                ForEach(browser.genres, id: \.self) { g in
                    Chip(title: g, selected: browser.genre == g) { browser.genre = g }
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.vertical, 6)
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: $browser.sort) {
                ForEach(SortOrder.allCases) { Text($0.label).tag($0) }
            }
            Picker("Order", selection: $browser.ascending) {
                Label("Ascending", systemImage: "arrow.up").tag(true)
                Label("Descending", systemImage: "arrow.down").tag(false)
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down.circle")
        }
        .accessibilityLabel("Sort")
    }


}


struct LibraryListRow: View {
    let item: BaseItem
    var body: some View {
        HStack(spacing: 14) {
            ArtworkImage(item.imageURL(.primary, width: 200), placeholderIcon: item.isSeries ? "tv" : "film", maxPixel: 200)
                .frame(width: 50, height: 75)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(alignment: .bottom) { if let p = item.progress { WatchProgressBar(p).padding(3) } }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(Fmt.metaLine(item)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let r = item.communityRating {
                    Label(String(format: "%.1f", r), systemImage: "star.fill").font(.caption2).foregroundStyle(Color.cineraAccent)
                }
            }
            Spacer()
            CornerBadge(item)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

struct LibraryFilterSheet: View {
    let browser: LibraryBrowser
    @Environment(\.dismiss) private var dismiss
    private let decades = [2020, 2010, 2000, 1990, 1980, 1970, 1960, 1950]

    var body: some View {
        @Bindable var b = browser
        NavigationStack {
            Form {
                Picker("Show", selection: $b.filter) {
                    ForEach(WatchFilter.allCases) { Text($0.label).tag($0) }
                }
                Picker("Genre", selection: $b.genre) {
                    Text("Any").tag(String?.none)
                    ForEach(browser.genres, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                Picker("Decade", selection: $b.decade) {
                    Text("Any").tag(Int?.none)
                    ForEach(decades, id: \.self) { Text("\(String($0))s").tag(Int?.some($0)) }
                }
                Picker("Resolution", selection: $b.resolution) {
                    ForEach(ResolutionFilter.allCases) { Text($0.label).tag($0) }
                }
                if !browser.ratings.isEmpty {
                    Picker("Age Rating", selection: $b.rating) {
                        Text("Any").tag(String?.none)
                        ForEach(browser.ratings, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                }
                if browser.activeFilterCount > 0 {
                    Button("Clear Filters", role: .destructive) { browser.clearFilters() }
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct PlaylistsRoute: Hashable {}
/// Collections or playlists holding films or TV.
struct KindGroupRoute: Hashable {
    let kind: ItemKind
    let playlists: Bool
}

struct KindGroupView: View {
    let route: KindGroupRoute
    @Environment(\.horizontalSizeClass) private var hSize

    private var items: [BaseItem] {
        let s = LibraryStore.shared
        return (route.playlists ? s.playlists(containing: route.kind) : s.collections(containing: route.kind)) ?? []
    }
    private var title: String {
        (route.kind == .movie ? "Film " : "TV ") + (route.playlists ? "Playlists" : "Collections")
    }

    var body: some View {
        ScrollView {
            if route.playlists {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: hSize == .regular ? 260 : 160), spacing: 16, alignment: .top)], spacing: 20) {
                    ForEach(items) { p in
                        GeometryReader { g in
                            NavigationLink(value: p) { PlaylistCard(playlist: p, width: g.size.width) }.buttonStyle(PressScaleStyle())
                        }
                        .aspectRatio(16 / 13, contentMode: .fit)
                    }
                }
                .padding(20)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: hSize == .regular ? 150 : 104, maximum: 200), spacing: 14, alignment: .top)],
                          spacing: 20) {
                    ForEach(items) { item in
                        GeometryReader { g in
                            NavigationLink(value: item) { PosterCard(item, width: g.size.width) }
                                .buttonStyle(PressScaleStyle())
                                .contextMenu { ItemMenu(item: item) }
                        }
                        .aspectRatio(2 / 3.5, contentMode: .fit)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
            }
        }
        .navigationTitle(title)
        .refreshable { await LibraryStore.shared.loadGroupings(force: true) }
        .task { await LibraryStore.shared.loadGroupings() }
    }
}

private struct LinkTile: View {
    let title: String
    let icon: String
    var body: some View {
        HStack {
            Label(title, systemImage: icon).font(.headline)
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Color.cineraSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
