import SwiftUI
import CineraCore

struct DownloadsView: View {
    @Environment(PlayerPresenter.self) private var presenter
    private var dl: DownloadManager { DownloadManager.shared }

    var body: some View {
        let movies = dl.downloadedMovies
        let shows = dl.downloadedSeries
        Group {
            if movies.isEmpty && shows.isEmpty {
                ContentUnavailableView {
                    Label("No Downloads", systemImage: "arrow.down.circle")
                } description: {
                    Text("Download films and shows to watch without a connection. Look for the download button on any title.")
                }
            } else {
                List {
                    StorageSummary()
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))

                    if !dl.activeDownloads.isEmpty {
                        Section("Downloading") {
                            ForEach(dl.activeDownloads) { r in DownloadRow(record: r) }
                        }
                    }
                    if !shows.isEmpty {
                        Section("TV Shows") {
                            ForEach(shows) { s in
                                NavigationLink {
                                    SeriesDownloadsView(series: s).background(CineraBackground())
                                } label: {
                                    SeriesDownloadRow(series: s)
                                }
                            }
                            .onDelete { idx in idx.map { shows[$0].id }.forEach(dl.deleteSeries) }
                        }
                    }
                    let done = movies.filter { !$0.state.isActive }
                    if !done.isEmpty {
                        Section("Films") {
                            ForEach(done) { r in DownloadRow(record: r) }
                                .onDelete { idx in idx.map { done[$0].id }.forEach(dl.delete) }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("Downloads")
        .toolbar {
            if !dl.records.isEmpty {
                Menu {
                    Button("Remove Watched", systemImage: "eye.slash") { dl.deleteWatched() }
                    Button("Remove All Downloads", systemImage: "trash", role: .destructive) { dl.deleteAll() }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
    }
}

struct StorageSummary: View {
    var body: some View {
        let used = DownloadManager.shared.totalBytes
        let free = DownloadManager.availableBytes ?? 0
        let total = max(Double(used + free), 1)
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.cineraSurface)
                    Capsule().fill(Color.cineraAccent).frame(width: max(g.size.width * Double(used) / total, 6))
                }
            }
            .frame(height: 8)
            HStack {
                Text("Cinera \(used.byteString)").foregroundStyle(Color.cineraAccent)
                Spacer()
                Text("\(free.byteString) available").foregroundStyle(.secondary)
            }
            .font(.caption.weight(.medium))
        }
    }
}

struct DownloadRow: View {
    let record: DownloadRecord
    @Environment(PlayerPresenter.self) private var presenter

    var body: some View {
        Button {
            if record.isComplete { presenter.play(record.item) }
        } label: {
            HStack(spacing: 14) {
                ArtworkImage(record.item.isEpisode ? record.item.episodeStillURL(width: 400) : record.item.imageURL(.primary, width: 300),
                             maxPixel: 400)
                    .frame(width: record.item.isEpisode ? 112 : 56, height: record.item.isEpisode ? 63 : 84)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(Fmt.title(record.item)).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if let s = Fmt.subtitle(record.item), !s.isEmpty {
                        Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    status
                }
                Spacer()
                DownloadStateIcon(record.id)
            }
        }
        .buttonStyle(.plain)
        .swipeActions {
            Button(role: .destructive) { DownloadManager.shared.delete(record.id) } label: { Label("Delete", systemImage: "trash") }
            if case .failed = record.state {
                Button { DownloadManager.shared.retry(record.id) } label: { Label("Retry", systemImage: "arrow.clockwise") }.tint(.blue)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch record.state {
        case .downloading:
            Text("\(record.bytesWritten.byteString) of ~\(record.bytesExpected.byteString)")
                .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
        case .completed:
            Text([record.quality.shortLabel, record.bytesWritten.byteString, record.item.isPlayed ? "Watched" : nil]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.caption2).foregroundStyle(.secondary)
        case .failed(let m):
            Text(m).font(.caption2).foregroundStyle(.red).lineLimit(1)
        case .queued: Text("Waiting…").font(.caption2).foregroundStyle(.secondary)
        case .preparing: Text("Preparing…").font(.caption2).foregroundStyle(.secondary)
        case .paused: Text("Paused").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct SeriesDownloadRow: View {
    let series: BaseItem
    var body: some View {
        let dl = DownloadManager.shared
        let eps = dl.episodes(forSeries: series.id)
        let bytes = eps.reduce(Int64(0)) { $0 + $1.bytesWritten }
        HStack(spacing: 14) {
            ArtworkImage(series.imageURL(.primary, width: 300), placeholderIcon: "tv", maxPixel: 300)
                .frame(width: 56, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(series.displayName).font(.subheadline.weight(.semibold))
                Text("\(eps.filter(\.isComplete).count) episodes · \(bytes.byteString)")
                    .font(.caption).foregroundStyle(.secondary)
                if let rule = dl.rules[series.id] {
                    Label(rule.summary, systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption2).foregroundStyle(Color.cineraAccent)
                }
            }
        }
    }
}

struct SeriesDownloadsView: View {
    let series: BaseItem
    private var dl: DownloadManager { DownloadManager.shared }

    var body: some View {
        let eps = dl.episodes(forSeries: series.id)
        let seasons = Dictionary(grouping: eps) { $0.item.parentIndexNumber ?? 0 }.sorted { $0.key < $1.key }
        List {
            if let rule = dl.rules[series.id] {
                Section("Smart Sync") {
                    Label(rule.summary, systemImage: "arrow.triangle.2.circlepath")
                    Button("Stop Smart Sync", role: .destructive) { dl.removeRule(seriesId: series.id) }
                }
            }
            ForEach(seasons, id: \.key) { season, records in
                Section(records.first?.item.seasonName ?? "Season \(season)") {
                    ForEach(records) { DownloadRow(record: $0) }
                        .onDelete { idx in idx.map { records[$0].id }.forEach(dl.delete) }
                }
            }
            Section {
                NavigationLink(value: series) { Label("Go to Show", systemImage: "tv") }
                Button("Remove All Episodes", role: .destructive) { dl.deleteSeries(series.id) }
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(series.displayName)
    }
}
