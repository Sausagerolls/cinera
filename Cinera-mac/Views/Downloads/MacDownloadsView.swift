import SwiftUI
import CineraCore

struct MacDownloadsView: View {
    @Environment(\.play) private var play
    private var dl: DownloadManager { DownloadManager.shared }

    var body: some View {
        let movies = dl.downloadedMovies.filter { !$0.state.isActive }
        let shows = dl.downloadedSeries
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                storage
                if dl.records.isEmpty {
                    ContentUnavailableView("No Downloads", systemImage: "arrow.down.circle",
                                           description: Text("Use the download button on any film or show to watch offline."))
                        .padding(.top, 60)
                }
                if !dl.activeDownloads.isEmpty {
                    group(dl.allPaused ? "Downloads Paused" : "Downloading",
                          subtitle: dl.allPaused ? "Nothing downloads until you resume." : nil) {
                        ForEach(dl.activeDownloads) { MacDownloadRow(record: $0) }
                    }
                }
                ForEach(shows) { s in
                    let eps = dl.episodes(forSeries: s.id).filter { !$0.state.isActive }
                    if !eps.isEmpty {
                        group(s.displayName, subtitle: dl.rules[s.id]?.summary, series: s) {
                            ForEach(eps) { MacDownloadRow(record: $0) }
                        }
                    }
                }
                if !movies.isEmpty {
                    group("Films") { ForEach(movies) { MacDownloadRow(record: $0) } }
                }
            }
            .padding(32)
        }
        .navigationTitle("Downloads")
        .toolbar {
            if dl.allPaused || !dl.activeDownloads.isEmpty {
                Button {
                    dl.allPaused ? dl.resumeAll() : dl.pauseAll()
                } label: {
                    Label(dl.allPaused ? "Resume Downloads" : "Pause Downloads",
                          systemImage: dl.allPaused ? "play.circle" : "pause.circle")
                }
                .help(dl.allPaused ? "Resume Downloads" : "Pause All Downloads")
            }
            Menu {
                Button("Remove Watched") { dl.deleteWatched() }
                Button("Remove All Downloads", role: .destructive) { dl.deleteAll() }
            } label: { Label("Manage", systemImage: "ellipsis.circle") }
            .disabled(dl.records.isEmpty)
        }
    }

    private var storage: some View {
        let used = dl.totalBytes
        let free = DownloadManager.availableBytes ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.cineraSurface)
                    Capsule().fill(Color.cineraAccent).frame(width: max(g.size.width * Double(used) / max(Double(used + free), 1), 6))
                }
            }
            .frame(height: 8)
            HStack {
                Text("Cinera uses \(used.byteString)").foregroundStyle(Color.cineraAccent)
                Spacer()
                Text("\(free.byteString) available").foregroundStyle(.secondary)
            }
            .font(.callout.weight(.medium))
        }
        .frame(maxWidth: 700)
    }

    private func group<C: View>(_ title: String, subtitle: String? = nil, series: BaseItem? = nil, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).sectionTitleStyle()
                if let subtitle {
                    Label(subtitle, systemImage: "arrow.triangle.2.circlepath").font(.caption).foregroundStyle(Color.cineraAccent)
                }
                Spacer()
                if let series {
                    NavigationLink("Go to Show", value: series).buttonStyle(.link)
                    Button("Remove All", role: .destructive) { dl.deleteSeries(series.id) }.buttonStyle(.link)
                }
            }
            VStack(spacing: 0) { content() }
                .background(Color.cineraSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

struct MacDownloadRow: View {
    let record: DownloadRecord
    @Environment(\.play) private var play
    @State private var hover = false

    var body: some View {
        HStack(spacing: 14) {
            ArtworkImage(record.item.isEpisode ? record.item.episodeStillURL(width: 400) : record.item.imageURL(.primary, width: 300), maxPixel: 400)
                .frame(width: record.item.isEpisode ? 96 : 40, height: record.item.isEpisode ? 54 : 60)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(record.item.isEpisode ? "\(record.item.episodeCode ?? "") · \(record.item.displayName)" : Fmt.title(record.item))
                    .font(.callout.weight(.semibold)).lineLimit(1)
                Group {
                    switch record.state {
                    case .downloading:
                        ProgressView(value: record.progress).frame(maxWidth: 240)
                        Text("\(record.bytesWritten.byteString) of ~\(record.bytesExpected.byteString)")
                    case .completed:
                        Text([record.quality.shortLabel, record.bytesWritten.byteString, record.item.isPlayed ? "Watched" : nil].compactMap { $0 }.joined(separator: " · "))
                    case .failed(let m): Text(m).foregroundStyle(.red)
                    case .queued: Text("Waiting…")
                    case .preparing: Text("Preparing…")
                    case .paused: Text("Paused")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if record.isComplete {
                Button { play(record.item) } label: { Image(systemName: "play.fill") }.buttonStyle(.borderless)
            }
            if case .failed = record.state {
                Button { DownloadManager.shared.retry(record.id) } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless)
            }
            Button { DownloadManager.shared.delete(record.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .opacity(hover ? 1 : 0.4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(hover ? Color.white.opacity(0.04) : .clear)
        .onHover { hover = $0 }
        .onTapGesture(count: 2) { if record.isComplete { play(record.item) } }
    }
}
