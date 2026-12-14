import SwiftUI
import CineraCore

struct SearchView: View {
    /// Changes whenever the Search tab is chosen: focus the search field then.
    var activation = 0
    @FocusState private var searchFocused: Bool
    @State private var handledActivation = 0
    @State private var query = ""
    @State private var results: [BaseItem] = []
    @State private var searching = false
    @Environment(\.zoomNamespace) private var zoom
    @Environment(\.horizontalSizeClass) private var hSize

    private var movies: [BaseItem] { results.filter(\.isMovie) }
    private var shows: [BaseItem] { results.filter(\.isSeries) }
    private var episodes: [BaseItem] { results.filter(\.isEpisode) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if query.isEmpty {
                    let recent = SearchHistory.items
                    if recent.isEmpty {
                        ContentUnavailableView("Search Your Library", systemImage: "magnifyingglass",
                                               description: Text("Find films, shows and episodes."))
                            .padding(.top, 80)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Recent Searches").sectionTitleStyle()
                                Spacer()
                                Button("Clear") { SearchHistory.clear(); query = " "; query = "" }.font(.subheadline)
                            }
                            ForEach(recent, id: \.self) { term in
                                Button { query = term } label: {
                                    Label(term, systemImage: "clock.arrow.circlepath")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 8)
                                }
                                .buttonStyle(.plain)
                                Divider()
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                } else if results.isEmpty && !searching {
                    ContentUnavailableView.search(text: query).padding(.top, 80)
                }
                grid("Films", movies)
                grid("TV Shows", shows)
                if !episodes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Episodes").sectionTitleStyle().padding(.horizontal, 20)
                        ForEach(episodes.prefix(20)) { e in
                            NavigationLink(value: e) {
                                HStack(spacing: 12) {
                                    ArtworkImage(e.episodeStillURL(width: 400), maxPixel: 400)
                                        .spoilerBlur(e)
                                        .frame(width: 112, height: 63)
                                        .clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(e.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                                        Text([e.seriesName, e.episodeCode].compactMap { $0 }.joined(separator: " · "))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 20)
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.vertical)
        }
        .navigationTitle("Search")
        .searchable(text: $query, prompt: "Films, shows, episodes")
        .searchFocused($searchFocused)
        // Only when the tab is chosen, not when coming back from a title.
        .onAppear { focusSearch() }
        .onChange(of: activation) { focusSearch() }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else { results = []; return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            searching = true
            if Connectivity.shared.isOffline {
                let all = OfflineCatalog.movies + OfflineCatalog.series + DownloadManager.shared.records.values.map(\.item).filter(\.isEpisode)
                results = all.filter { ($0.name ?? "").localizedCaseInsensitiveContains(q) || ($0.seriesName ?? "").localizedCaseInsensitiveContains(q) }
            } else {
                results = (try? await Session.shared.client?.search(q)) ?? []
            }
            if !results.isEmpty { SearchHistory.add(q) }
            searching = false
        }
    }

    /// The tab switch animates in first; focusing during it is ignored.
    private func focusSearch() {
        guard activation != handledActivation else { return }
        handledActivation = activation
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            searchFocused = true
        }
    }

    @ViewBuilder
    private func grid(_ title: String, _ items: [BaseItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).sectionTitleStyle().padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { item in
                            NavigationLink(value: item) {
                                PosterCard(item, width: hSize == .regular ? 150 : 118).zoomSource(item.id, zoom)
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
