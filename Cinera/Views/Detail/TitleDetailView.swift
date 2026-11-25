import SwiftUI
import CineraCore

/// Film, episode or video detail page.
struct TitleDetailView: View {
    @State private var item: BaseItem
    @State private var similar: [BaseItem] = []
    @Environment(PlayerPresenter.self) private var presenter
    @Environment(\.horizontalSizeClass) private var hSize

    init(seed: BaseItem) { _item = State(initialValue: seed) }

    private var regular: Bool { hSize == .regular }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                ZStack(alignment: .bottom) {
                    DetailBackdrop(item: item, height: regular ? 520 : 430)
                    headerText
                }
                actions
                if let o = item.overview, !o.isEmpty {
                    OverviewText(text: o).padding(.horizontal, 20).frame(maxWidth: 760, alignment: .leading)
                }
                if !item.qualityBadges.isEmpty {
                    HStack(spacing: 6) { ForEach(item.qualityBadges, id: \.self) { QualityBadge($0) } }
                        .padding(.horizontal, 20)
                }
                ExtrasSection(item: item)
                CastRail(people: item.people ?? [])
                InfoGrid(item: item)
                SimilarRail(items: similar)
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task(id: item.id) { await load() }
        .onChange(of: presenter.request == nil) { _, closed in if closed { Task { await load() } } }
        .onChange(of: LibraryStore.shared.userDataRevision) { _, _ in Task { await load() } }
    }

    private var headerText: some View {
        VStack(alignment: regular ? .leading : .center, spacing: 10) {
            if item.isEpisode {
                NavigationLink(value: BaseItem(id: item.seriesId ?? "", name: item.seriesName, type: .series)) {
                    HStack(spacing: 4) {
                        Text(item.seriesName ?? "")
                        Image(systemName: "chevron.right").font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
                Text(item.displayName)
                    .font(.system(size: 30, weight: .bold, design: .serif))
                    .multilineTextAlignment(regular ? .leading : .center)
                Text([item.episodeCode, Fmt.airDate(item.premiereDate), Fmt.runtime(item.runtime)].compactMap { $0 }.joined(separator: "  ·  "))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            } else {
                TitleLogo(item: item, maxWidth: regular ? 420 : 280, maxHeight: 120,
                          alignment: regular ? .leading : .center)
                Text(Fmt.metaLine(item))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if let r = item.communityRating {
                    Label(String(format: "%.1f", r), systemImage: "star.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.cineraAccent)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: regular ? .leading : .center)
        .padding(.horizontal, regular ? 40 : 20)
    }

    private var actions: some View {
        VStack(spacing: 18) {
            VStack(spacing: 8) {
                PrimaryButton(title: item.progress != nil ? "Resume" : "Play", icon: "play.fill") {
                    presenter.play(item)
                }
                if let p = item.progress {
                    HStack(spacing: 10) {
                        WatchProgressBar(p)
                        Text(Fmt.remaining(item) ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: 420)
            HStack(spacing: 18) {
                if item.progress != nil {
                    ActionCircle(icon: "arrow.counterclockwise", label: "Restart") { presenter.play(item, from: 0) }
                }
                DownloadActionCircle(item: item)
                if !item.isEpisode { WatchlistActionCircle(item: item) }
                ActionCircle(icon: item.isPlayed ? "checkmark.circle.fill" : "checkmark.circle",
                             label: item.isPlayed ? "Watched" : "Unwatched", active: item.isPlayed) {
                    Task {
                        if await LibraryStore.shared.setPlayed(item, !item.isPlayed) {
                            item.userData = item.userData ?? UserItemData()
                            item.userData?.played = !(item.userData?.played ?? false)
                        }
                    }
                }
                .disabled(Connectivity.shared.isOffline)
                ActionCircle(icon: item.isFavorite ? "heart.fill" : "heart", label: "Favourite", active: item.isFavorite) {
                    Task {
                        if let v = await LibraryStore.shared.toggleFavourite(item) {
                            item.userData = item.userData ?? UserItemData()
                            item.userData?.isFavorite = v
                        }
                    }
                }
                .disabled(Connectivity.shared.isOffline)
            }
        }
        .frame(maxWidth: .infinity, alignment: regular ? .leading : .center)
        .padding(.horizontal, regular ? 40 : 20)
    }

    private func load() async {
        guard let client = Session.shared.client, !Connectivity.shared.isOffline else {
            if let r = DownloadManager.shared.record(for: item.id) { item = r.item }
            return
        }
        if let full = try? await client.item(item.id) {
            withAnimation(.easeOut(duration: 0.2)) { item = full }
        }
        if similar.isEmpty, !item.isEpisode {
            similar = (try? await client.similar(item.id)) ?? []
        }
    }
}
