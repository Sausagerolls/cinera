import SwiftUI
import CineraCore

/// Routes to the right detail page for an item type.
struct ItemDetailView: View {
    let item: BaseItem

    var body: some View {
        switch item.type {
        case .episode where item.seriesId != nil:
            // Episodes open on their show's page, details in a sheet.
            SeriesDetailView(seed: BaseItem(id: item.seriesId!, name: item.seriesName, type: .series),
                             initialSeasonId: item.seasonId, focusEpisode: item)
        case .series:
            SeriesDetailView(seed: item)
        case .person:
            PersonDetailView(person: item)
        case .boxSet:
            CollectionDetailView(seed: item)
        case .playlist:
            PlaylistDetailView(playlist: item)
        case .season:
            if let sid = item.seriesId {
                SeriesDetailView(seed: BaseItem(id: sid, name: item.seriesName, type: .series), initialSeasonId: item.id)
            } else {
                TitleDetailView(seed: item)
            }
        default:
            TitleDetailView(seed: item)
        }
    }
}

// MARK: - Shared header

/// Big backdrop that stretches on pull-down, fading into the page.
struct DetailBackdrop: View {
    let item: BaseItem
    let height: CGFloat

    var body: some View {
        GeometryReader { g in
            let minY = g.frame(in: .scrollView).minY
            let stretch = max(minY, 0)
            ArtworkImage(item.imageURL(.backdrop, width: 1920), maxPixel: 2000)
                .frame(width: g.size.width, height: height + stretch)
                .clipped()
                .overlay {
                    // Fades into the page (light or dark); a page-coloured
                    // shade at the top keeps the status bar readable.
                    LinearGradient(stops: [
                        .init(color: Color.cineraBase.opacity(0.45), location: 0),
                        .init(color: .clear, location: 0.25),
                        .init(color: Color.cineraBase.opacity(0.6), location: 0.7),
                        .init(color: Color.cineraBase, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                }
                .offset(y: -stretch)
        }
        .frame(height: height)
    }
}

/// Round icon button used under the Play button.
struct ActionCircle: View {
    let icon: String
    let label: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(active ? Color.cineraAccent : .primary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 50, height: 50)
                    .cineraGlass(in: Circle(), interactive: true)
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 64)
        }
        .buttonStyle(PressScaleStyle())
    }
}

/// Download control with live state for a film or episode.
struct DownloadActionCircle: View {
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
            case .completed:
                Button("Remove Download", systemImage: "trash", role: .destructive) { dl.delete(item.id) }
            case .failed:
                Button("Retry", systemImage: "arrow.clockwise") { dl.retry(item.id) }
                Button("Cancel", systemImage: "xmark", role: .destructive) { dl.delete(item.id) }
            case .paused:
                Button("Resume", systemImage: "play") { dl.retry(item.id) }
                Button("Cancel", systemImage: "xmark", role: .destructive) { dl.delete(item.id) }
            default:
                Button("Pause", systemImage: "pause") { dl.pause(item.id) }
                Button("Cancel Download", systemImage: "xmark", role: .destructive) { dl.delete(item.id) }
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    switch r?.state {
                    case .downloading, .preparing:
                        ProgressRing(progress: r?.progress ?? 0).scaleEffect(1.25)
                    case .completed:
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.cineraAccent)
                    case .queued:
                        Image(systemName: "clock")
                    case .failed:
                        Image(systemName: "exclamationmark.circle").foregroundStyle(.red)
                    case .paused:
                        Image(systemName: "pause.circle")
                    case nil:
                        Image(systemName: "arrow.down.circle")
                    }
                }
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 50, height: 50)
                .cineraGlass(in: Circle(), interactive: true)
                Text(label(r))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 64)
        }
        .disabled(Connectivity.shared.isOffline && r == nil)
    }

    private func label(_ r: DownloadRecord?) -> String {
        switch r?.state {
        case .downloading: return "\(Int((r?.progress ?? 0) * 100))%"
        case .preparing: return "Preparing"
        case .queued: return "Queued"
        case .completed: return "Downloaded"
        case .failed: return "Failed"
        case .paused: return "Paused"
        case nil: return "Download"
        }
    }
}

/// Expandable overview text.
struct OverviewText: View {
    let text: String
    @State private var expanded = false

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(expanded ? nil : 4)
            .animation(.easeInOut, value: expanded)
            .onTapGesture { expanded.toggle() }
    }
}

struct CastRail: View {
    let people: [Person]

    var body: some View {
        let cast = people.filter { $0.type == "Actor" }.prefix(20)
        if !cast.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Cast").sectionTitleStyle().padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(cast)) { p in
                            NavigationLink(value: BaseItem(person: p)) {
                            VStack(spacing: 6) {
                                ArtworkImage(Session.shared.client?.personImageURL(p), placeholderIcon: "person.fill", maxPixel: 300)
                                    .frame(width: 84, height: 84)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(Color.cineraStroke))
                                Text(p.name ?? "").font(.caption.weight(.semibold)).lineLimit(1)
                                Text(p.role ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(width: 92)
                            }
                            .buttonStyle(PressScaleStyle())
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollClipDisabled()
            }
        }
    }
}

/// Director, writers, studio, genres in a quiet two-column block.
struct InfoGrid: View {
    let item: BaseItem

    var body: some View {
        let people = item.people ?? []
        let rows: [(String, String)] = [
            ("Directed by", people.filter { $0.type == "Director" }.compactMap(\.name).joined(separator: ", ")),
            ("Written by", people.filter { $0.type == "Writer" }.compactMap(\.name).prefix(3).joined(separator: ", ")),
            ("Studio", (item.studios ?? []).compactMap(\.name).prefix(2).joined(separator: ", ")),
            ("Genres", (item.genres ?? []).joined(separator: ", ")),
            ("Released", Fmt.airDate(item.premiereDate) ?? ""),
            ("File", fileLine),
        ].filter { !$0.1.isEmpty }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(rows, id: \.0) { row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.0).font(.footnote).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
                        Text(row.1).font(.footnote)
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private var fileLine: String {
        guard let s = item.mediaSources?.first else { return "" }
        var parts: [String] = []
        if let c = s.container { parts.append(c.uppercased()) }
        if let v = s.videoStream {
            parts.append([v.codec?.uppercased(), v.height.map { "\($0)p" }].compactMap { $0 }.joined(separator: " "))
        }
        if let size = s.size { parts.append(size.byteString) }
        return parts.joined(separator: " · ")
    }
}

struct SimilarRail: View {
    let items: [BaseItem]
    @Environment(\.zoomNamespace) private var zoom

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("More Like This").sectionTitleStyle().padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { item in
                            NavigationLink(value: item) {
                                PosterCard(item, width: 118).zoomSource(item.id, zoom)
                            }
                            .buttonStyle(PressScaleStyle())
                            .contextMenu { ItemMenu(item: item) }
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollClipDisabled()
            }
        }
    }
}

/// Bookmark button for the server-side watchlist.
struct WatchlistActionCircle: View {
    let item: BaseItem
    @State private var busy = false
    var body: some View {
        let on = Watchlist.shared.contains(item.id)
        ActionCircle(icon: on ? "bookmark.fill" : "bookmark", label: "Watchlist", active: on) {
            guard !busy else { return }
            busy = true
            Task { await Watchlist.shared.toggle(item); busy = false }
        }
        .disabled(Connectivity.shared.isOffline)
        .task { if !Watchlist.shared.loaded { await Watchlist.shared.load() } }
    }
}

/// An actor or crew member and everything they're in.
struct PersonDetailView: View {
    let person: BaseItem
    @State private var full: BaseItem?
    @State private var credits: [BaseItem] = []
    @State private var loading = true
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.zoomNamespace) private var zoom

    var body: some View {
        let p = full ?? person
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(spacing: 14) {
                    ArtworkImage(p.imageURL(.primary, width: 500), placeholderIcon: "person.fill", maxPixel: 500)
                        .frame(width: 150, height: 150)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(Color.cineraStroke))
                        .shadow(color: .black.opacity(0.4), radius: 16, y: 8)
                    Text(p.displayName).font(.system(size: 30, weight: .bold, design: .serif))
                    if let born = p.premiereDate {
                        Text("Born \(born.formatted(date: .long, time: .omitted))" + (p.productionLocations?.first.map { " · \($0)" } ?? ""))
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
                if let o = p.overview, !o.isEmpty {
                    OverviewText(text: o).padding(.horizontal, 20).frame(maxWidth: 760, alignment: .leading)
                }
                grid("Films", credits.filter(\.isMovie))
                grid("TV Shows", credits.filter(\.isSeries))
                if loading { ProgressView().frame(maxWidth: .infinity) }
            }
            .padding(.bottom, 40)
        }
        .navigationTitle(p.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard let client = Session.shared.client else { return }
            async let f = try? client.item(person.id)
            async let c = try? client.personItems(person.id)
            full = await f
            credits = await c ?? []
            loading = false
        }
    }

    @ViewBuilder
    private func grid(_ title: String, _ items: [BaseItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).sectionTitleStyle().padding(.horizontal, 20)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: hSize == .regular ? 140 : 100), spacing: 14, alignment: .top)], spacing: 18) {
                    ForEach(items) { item in
                        GeometryReader { g in
                            NavigationLink(value: item) { PosterCard(item, width: g.size.width).zoomSource(item.id, zoom) }
                                .buttonStyle(PressScaleStyle())
                                .contextMenu { ItemMenu(item: item) }
                        }
                        .aspectRatio(2 / 3.5, contentMode: .fit)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }
}

/// A box set / collection.
struct CollectionDetailView: View {
    @State private var collection: BaseItem
    @State private var items: [BaseItem] = []
    @Environment(PlayerPresenter.self) private var presenter
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.zoomNamespace) private var zoom

    init(seed: BaseItem) { _collection = State(initialValue: seed) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ZStack(alignment: .bottom) {
                    DetailBackdrop(item: collection, height: hSize == .regular ? 460 : 360)
                    VStack(spacing: 8) {
                        TitleLogo(item: collection, maxWidth: 320, maxHeight: 110)
                        Text("\(items.count) titles").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 20)
                }
                if let first = items.first(where: { !$0.isPlayed }) ?? items.first {
                    PrimaryButton(title: first.progress != nil ? "Resume \(first.displayName)" : "Play \(first.displayName)", icon: "play.fill") {
                        presenter.play(first)
                    }
                    .frame(maxWidth: 420)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                }
                if let o = collection.overview, !o.isEmpty {
                    OverviewText(text: o).padding(.horizontal, 20)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: hSize == .regular ? 150 : 104), spacing: 14, alignment: .top)], spacing: 18) {
                    ForEach(items) { item in
                        GeometryReader { g in
                            NavigationLink(value: item) { PosterCard(item, width: g.size.width).zoomSource(item.id, zoom) }
                                .buttonStyle(PressScaleStyle())
                                .contextMenu { ItemMenu(item: item) }
                        }
                        .aspectRatio(2 / 3.5, contentMode: .fit)
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task {
            guard let client = Session.shared.client else { return }
            if let full = try? await client.item(collection.id) { collection = full }
            items = (try? await client.collectionItems(collection.id)) ?? []
        }
    }
}

/// Trailers (local files play in Cinera, YouTube ones open in the browser),
/// special features and chapters.
struct ExtrasSection: View {
    let item: BaseItem
    @State private var trailers: [BaseItem] = []
    @State private var extras: [BaseItem] = []
    @Environment(PlayerPresenter.self) private var presenter
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            if !(item.remoteTrailers ?? []).isEmpty || !trailers.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(trailers) { t in
                            Button { presenter.play(t, from: 0) } label: {
                                Label(t.name ?? "Trailer", systemImage: "play.rectangle").lineLimit(1)
                            }
                            .buttonStyle(.bordered)
                        }
                        ForEach(Array((item.remoteTrailers ?? []).enumerated()), id: \.offset) { _, t in
                            if let s = t.url, let url = URL(string: s) {
                                Button { openURL(url) } label: {
                                    Label(t.name ?? "Trailer", systemImage: "play.rectangle.on.rectangle").lineLimit(1)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            if !extras.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Extras").sectionTitleStyle().padding(.horizontal, 20)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(extras) { e in
                                Button { presenter.play(e, from: 0) } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ArtworkImage(e.episodeStillURL(width: 500), placeholderIcon: "sparkles.tv", maxPixel: 500)
                                            .spoilerBlur(e)
                                            .frame(width: 220, height: 124)
                                            .clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                            .overlay { PlayGlyph().scaleEffect(0.8) }
                                        Text(e.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                                        Text([e.extraType, Fmt.runtime(e.runtime)].compactMap { $0 }.joined(separator: " · "))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    .frame(width: 220, alignment: .leading)
                                }
                                .buttonStyle(PressScaleStyle())
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .scrollClipDisabled()
                }
            }
            ChaptersRail(item: item)
        }
        .task(id: item.id) {
            guard let client = Session.shared.client, !Connectivity.shared.isOffline else { return }
            if (item.localTrailerCount ?? 0) > 0 { trailers = (try? await client.localTrailers(item.id)) ?? [] }
            if (item.specialFeatureCount ?? 0) > 0 { extras = (try? await client.specialFeatures(item.id)) ?? [] }
        }
    }
}

struct ChaptersRail: View {
    let item: BaseItem
    @Environment(PlayerPresenter.self) private var presenter

    var body: some View {
        let chapters = item.chapters ?? []
        if chapters.count > 1, item.isPlayable {
            VStack(alignment: .leading, spacing: 12) {
                Text("Chapters").sectionTitleStyle().padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(chapters.enumerated()), id: \.offset) { i, ch in
                            let start = Double(ch.startPositionTicks ?? 0) / 10_000_000
                            Button { presenter.play(item, from: start) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    ArtworkImage(ch.imageTag != nil ? Session.shared.client?.chapterImageURL(itemId: item.id, index: i, tag: ch.imageTag) : item.imageURL(.backdrop, width: 400),
                                                 placeholderIcon: "film", maxPixel: 400)
                                        .frame(width: 180, height: 101)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    Text(ch.name ?? "Chapter \(i + 1)").font(.caption.weight(.semibold)).lineLimit(1)
                                    Text(Fmt.clock(start)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                .frame(width: 180, alignment: .leading)
                            }
                            .buttonStyle(PressScaleStyle())
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollClipDisabled()
            }
        }
    }
}

/// Per-show playback choices (Pro).
struct ShowPresetSheet: View {
    let series: BaseItem
    @State private var preset: ShowPreset
    @Environment(\.dismiss) private var dismiss

    init(series: BaseItem) {
        self.series = series
        _preset = State(initialValue: ShowPresets.shared.presets[series.id] ?? ShowPreset())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Audio Language", selection: $preset.audioLanguage) {
                        Text("App Default").tag(String?.none)
                        ForEach(LanguageList.common, id: \.code) { Text($0.name).tag(String?.some($0.code)) }
                    }
                    Picker("Subtitles", selection: $preset.subtitleLanguage) {
                        Text("App Default").tag(String?.none)
                        Text("Off").tag(String?.some("off"))
                        ForEach(LanguageList.common, id: \.code) { Text($0.name).tag(String?.some($0.code)) }
                    }
                    Picker("Intros", selection: $preset.skipIntros) {
                        Text("App Default").tag(String?.none)
                        ForEach(SkipMode.allCases) { Text($0.label).tag(String?.some($0.rawValue)) }
                    }
                    Picker("Quality", selection: $preset.bitrate) {
                        Text("App Default").tag(Int?.none)
                        ForEach(Bitrate.allCases) { Text($0.label).tag(Int?.some($0.rawValue)) }
                    }
                } footer: {
                    Text("Used every time you play an episode of \(series.displayName).")
                }
                if !preset.isEmpty {
                    Button("Reset to App Defaults", role: .destructive) { preset = ShowPreset() }
                }
            }
            .navigationTitle("Playback for This Show")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { ShowPresets.shared.set(preset, for: series.id); dismiss() }
                }
            }
        }
    }
}

// MARK: - Playlists

struct PlaylistCard: View {
    let playlist: BaseItem
    let width: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ArtworkImage(playlist.imageURL(.primary, width: Int(width * 2)) ?? playlist.imageURL(.backdrop, width: Int(width * 2)),
                         placeholderIcon: "music.note.list", maxPixel: Int(width * 2))
                .frame(width: width, height: width * 9 / 16)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cineraStroke, lineWidth: 0.5))
            Text(playlist.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text("\(playlist.childCount ?? 0) items").font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: width, alignment: .leading)
    }
}

struct PlaylistsView: View {
    @State private var playlists: [BaseItem] = []
    @State private var loaded = false
    @Environment(\.horizontalSizeClass) private var hSize
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: hSize == .regular ? 260 : 160), spacing: 16, alignment: .top)], spacing: 20) {
                ForEach(playlists) { p in
                    GeometryReader { g in
                        NavigationLink(value: p) { PlaylistCard(playlist: p, width: g.size.width) }.buttonStyle(PressScaleStyle())
                    }
                    .aspectRatio(16 / 13, contentMode: .fit)
                }
            }
            .padding(20)
            if loaded && playlists.isEmpty {
                ContentUnavailableView("No Playlists", systemImage: "music.note.list",
                                       description: Text("Playlists you make in Jellyfin appear here."))
            }
        }
        .navigationTitle("Playlists")
        .task {
            playlists = (try? await Session.shared.client?.playlists()) ?? []
            loaded = true
        }
    }
}

struct PlaylistDetailView: View {
    let playlist: BaseItem
    @State private var items: [BaseItem] = []
    @State private var summary = ""
    @State private var downloading = false
    @State private var paywall = false
    @State private var name: String?
    @State private var renaming = false
    @State private var confirmDelete = false
    @Environment(PlayerPresenter.self) private var presenter
    @Environment(\.dismiss) private var dismiss
    private var store: PlaylistStore { PlaylistStore.shared }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(name ?? playlist.displayName).font(.system(size: 30, weight: .bold, design: .serif))
                    Text(summary)
                        .font(.footnote).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        PrimaryButton(title: "Play", icon: "play.fill") { presenter.play(queue: items) }
                        PrimaryButton(title: "Shuffle", icon: "shuffle") { presenter.play(queue: items.shuffled()) }
                    }
                    .disabled(!items.contains(where: \.isPlayable))
                }
                .listRowBackground(Color.clear)
            }
            Section {
                // One view per entry so the list can build rows lazily.
                ForEach(Array(items.enumerated()), id: \.element.playlistItemId) { i, item in
                    PlaylistEntryRow(item: item,
                                     play: { presenter.play(queue: items, at: i) },
                                     remove: { Task { await store.remove([item], from: playlist) } })
                }
                .onDelete { offsets in
                    let gone = offsets.map { items[$0] }
                    items.remove(atOffsets: offsets)
                    Task { await store.remove(gone, from: playlist) }
                }
                .onMove { from, to in
                    guard let i = from.first else { return }
                    let entry = items[i]
                    items.move(fromOffsets: from, toOffset: to)
                    let newIndex = items.firstIndex { $0.playlistItemId == entry.playlistItemId } ?? 0
                    Task { await store.move(entry, in: playlist, to: newIndex) }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !Connectivity.shared.isOffline {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { downloading = true } label: {
                        Image(systemName: DownloadManager.shared.playlistRules[playlist.id] != nil
                              ? "arrow.triangle.2.circlepath.circle.fill" : "arrow.down.circle")
                    }
                    .accessibilityLabel("Download playlist")
                }
                ToolbarItem(placement: .topBarTrailing) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { renaming = true } label: { Label("Rename", systemImage: "pencil") }
                        Button(role: .destructive) { confirmDelete = true } label: { Label("Delete Playlist", systemImage: "trash") }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("Playlist options")
                }
            }
        }
        .sheet(isPresented: $renaming) { RenamePlaylistSheet(playlist: playlist) { name = $0 } }
        .sheet(isPresented: $downloading) {
            PlaylistDownloadSheet(playlist: playlist) { downloading = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { paywall = true } }
        }
        .sheet(isPresented: $paywall) { PaywallView() }
        .confirmationDialog("Delete \(name ?? playlist.displayName)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Playlist", role: .destructive) {
                Task { await store.delete(playlist); dismiss() }
            }
        } message: { Text("The titles stay in your library.") }
        .task(id: store.revision) { items = (try? await Session.shared.client?.playlistItems(playlist.id)) ?? items }
        .onChange(of: items, initial: true) { _, list in summary = PlaylistSummary.text(list) }
    }
}

private struct PlaylistEntryRow: View {
    let item: BaseItem
    let play: () -> Void
    let remove: () -> Void

    var body: some View {
        if item.isAudio {
            AudioEntryRow(item: item)
                .contextMenu {
                    Button(role: .destructive, action: remove) { Label("Remove from Playlist", systemImage: "minus.circle") }
                }
        } else {
            Button(action: play) {
                HStack(spacing: 12) {
                    ArtworkImage(item.isEpisode ? item.episodeStillURL(width: 400) : item.imageURL(.thumb, width: 400), maxPixel: 400)
                        .spoilerBlur(item)
                        .frame(width: 112, height: 63)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(alignment: .bottom) { if let p = item.progress { WatchProgressBar(p).padding(4) } }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Fmt.title(item)).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(Fmt.subtitle(item) ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if item.isPlayed { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.cineraAccent).font(.caption) }
                }
            }
            .buttonStyle(.plain)
            .contextMenu {
                NavigationLink(value: item) { Label("Details", systemImage: "info.circle") }
                ItemMenu(item: item)
                Button(role: .destructive, action: remove) { Label("Remove from Playlist", systemImage: "minus.circle") }
            }
        }
    }
}
