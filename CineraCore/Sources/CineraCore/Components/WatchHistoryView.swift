import SwiftUI

/// Everything watched recently, grouped by day, to resume, rewatch or take
/// out of the history (marks it unwatched).
public struct WatchHistoryView: View {
    let play: (BaseItem, TimeInterval?) -> Void
    @State private var items: [BaseItem] = []
    @State private var loading = true
    @State private var error: String?
    @State private var filter: Filter = .all

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", films = "Films", episodes = "Episodes"
        var id: String { rawValue }
    }

    /// `play(item, start)`: start nil resumes, 0 starts over.
    public init(play: @escaping (BaseItem, TimeInterval?) -> Void) { self.play = play }

    private var shown: [BaseItem] {
        switch filter {
        case .all: return items
        case .films: return items.filter(\.isMovie)
        case .episodes: return items.filter(\.isEpisode)
        }
    }

    private var days: [(day: Date, items: [BaseItem])] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: shown) { cal.startOfDay(for: $0.userData?.lastPlayedDate ?? .distantPast) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0] ?? []) }
    }

    public var body: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $filter) {
                ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 360)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            if loading && items.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if shown.isEmpty {
                ContentUnavailableView("Nothing Watched Yet", systemImage: "clock.arrow.circlepath",
                                       description: Text(Connectivity.shared.isOffline
                                                         ? "History comes from your server. Connect to see it."
                                                         : (error ?? "Films and episodes you watch appear here.")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(days, id: \.day) { group in
                        Section(Self.dayTitle(group.day)) {
                            ForEach(group.items) { item in row(item) }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("History")
        .task(id: LibraryStore.shared.userDataRevision) { await load() }
        .refreshable { await load() }
    }

    private func row(_ item: BaseItem) -> some View {
        HStack(spacing: 12) {
            Button { play(item, nil) } label: {
                ArtworkImage(item.isEpisode ? item.episodeStillURL(width: 400) : (item.imageURL(.thumb, width: 400) ?? item.imageURL(.backdrop, width: 400)),
                             placeholderIcon: item.isEpisode ? "tv" : "film", maxPixel: 400)
                    .frame(width: 112, height: 63)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(alignment: .bottom) { if let p = item.progress { WatchProgressBar(p).padding(4) } }
                    .overlay { Image(systemName: "play.fill").font(.title3).foregroundStyle(.white).shadow(radius: 4) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play \(Fmt.title(item))")
            NavigationLink(value: item) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Fmt.title(item)).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if let sub = Fmt.subtitle(item) { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    Text(status(item)).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
        .contextMenu { menu(item) }
        #if os(iOS)
        .swipeActions {
            Button(role: .destructive) { Task { await forget(item) } } label: { Label("Remove", systemImage: "minus.circle") }
        }
        #endif
    }

    @ViewBuilder
    private func menu(_ item: BaseItem) -> some View {
        Button { play(item, nil) } label: { Label(item.progress != nil ? "Resume" : "Play", systemImage: "play.fill") }
        Button { play(item, 0) } label: { Label("Watch from the Beginning", systemImage: "arrow.counterclockwise") }
        Button(role: .destructive) { Task { await forget(item) } } label: {
            Label("Remove from History", systemImage: "minus.circle")
        }
    }

    private func status(_ item: BaseItem) -> String {
        let time = item.userData?.lastPlayedDate?.formatted(date: .omitted, time: .shortened) ?? ""
        if let p = item.progress { return "Stopped at \(Int(p * 100))% \u{00B7} \(time)" }
        return "Watched \u{00B7} \(time)"
    }

    /// Jellyfin keeps history as watched state: removing marks it unwatched.
    private func forget(_ item: BaseItem) async {
        items.removeAll { $0.id == item.id }
        _ = await LibraryStore.shared.setPlayed(item, false)
    }

    private func load() async {
        guard let client = Session.shared.client, !Connectivity.shared.isOffline else { loading = false; return }
        loading = true
        do { items = try await client.watchHistory(); error = nil }
        catch { self.error = error.localizedDescription }
        loading = false
    }

    static func dayTitle(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        if let days = cal.dateComponents([.day], from: d, to: Date()).day, days < 7 { return d.formatted(.dateTime.weekday(.wide)) }
        return d.formatted(date: .abbreviated, time: .omitted)
    }
}
