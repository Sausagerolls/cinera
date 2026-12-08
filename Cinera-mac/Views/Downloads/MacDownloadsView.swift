import SwiftUI
import CineraCore

struct MacDownloadsView: View {
    @Environment(\.play) private var play
    @Environment(\.openSettings) private var openSettings
    @State private var editingPlaylist: BaseItem?
    @State private var editingShow: BaseItem?
    @State private var paywall = false
    private var dl: DownloadManager { DownloadManager.shared }

    var body: some View {
        let movies = dl.downloadedMovies.filter { !$0.state.isActive }
        let shows = dl.downloadedSeries
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                DownloadStoragePanel {
                    UserDefaults.standard.set("downloads", forKey: "mac.settingsTab")
                    openSettings()
                }
                let monitored = MonitoredSource.all
                if !monitored.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Monitored").sectionTitleStyle()
                            Spacer()
                            MonitoredHeader().frame(maxWidth: 320)
                        }
                        VStack(spacing: 0) {
                            ForEach(monitored) { m in
                                HStack(spacing: 12) {
                                    NavigationLink(value: m.item) { MonitoredSourceRow(m).contentShape(Rectangle()) }
                                        .buttonStyle(.plain)
                                    Button("Settings\u{2026}") {
                                        if case .playlist = m { editingPlaylist = m.item } else { editingShow = m.item }
                                    }
                                    Button("Stop", role: .destructive) { m.stop() }
                                        .help("Stop syncing. What's downloaded stays.")
                                }
                                .padding(.horizontal, 14).padding(.vertical, 6)
                                .contextMenu {
                                    Button("Check Now") { Task { await dl.applyRules() } }
                                    Button("Stop Syncing", role: .destructive) { m.stop() }
                                }
                                if m.id != monitored.last?.id { Divider().opacity(0.4) }
                            }
                        }
                        .background(Color.cineraSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Text("New episodes and playlist items download automatically. Stopping keeps what's already downloaded.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if dl.records.isEmpty {
                    ContentUnavailableView("No Downloads", systemImage: "arrow.down.circle",
                                           description: Text("Use the download button on any film or show to watch offline."))
                        .frame(maxWidth: .infinity)
                        .containerRelativeFrame(.vertical, alignment: .center) { h, _ in monitored.isEmpty ? max(h - 360, 280) : 220 }
                }
                let failed = dl.failedDownloads
                if !failed.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        FailedDownloadsHeader()
                        VStack(spacing: 0) { ForEach(failed) { MacDownloadRow(record: $0) } }
                            .background(Color.cineraSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Text("Server and network problems are retried automatically up to \(DownloadManager.maxRetries) times before showing here.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !dl.activeDownloads.isEmpty {
                    group(dl.allPaused ? "Downloads Paused" : "Downloading",
                          subtitle: dl.allPaused ? "Nothing downloads until you resume." : nil) {
                        ForEach(dl.activeDownloads) { MacDownloadRow(record: $0) }
                    }
                }
                ForEach(shows) { s in
                    let eps = dl.episodes(forSeries: s.id).filter { !$0.state.isActive && !isFailed($0) }
                    if !eps.isEmpty {
                        group(s.displayName, subtitle: dl.rules[s.id]?.summary, series: s) {
                            ForEach(eps) { MacDownloadRow(record: $0) }
                        }
                    }
                }
                let films = movies.filter { !isFailed($0) }
                if !films.isEmpty {
                    group("Films") { ForEach(films) { MacDownloadRow(record: $0) } }
                }
            }
            .padding(32)
        }
        .navigationTitle("Downloads")
        .sheet(item: $editingPlaylist) { p in
            PlaylistDownloadSheet(playlist: p) { editingPlaylist = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { paywall = true } }
        }
        .sheet(isPresented: $paywall) { MacPaywall() }
        .sheet(item: $editingShow) { s in ShowSyncSettingsSheet(series: s) }
        #if DEBUG
        .task {
            if UserDefaults.standard.bool(forKey: "shotMonitored") {
                await dl.debugAddMonitored()
                if UserDefaults.standard.bool(forKey: "shotShowSettings"), let show = dl.rules.values.first {
                    try? await Task.sleep(for: .seconds(1))
                    editingShow = dl.containers[show.seriesId] ?? BaseItem(id: show.seriesId, name: show.seriesName, type: .series)
                }
            }
        }
        #endif
        .toolbar {
            Menu {
                Button("Remove Watched") { dl.deleteWatched() }
                Button("Remove All Downloads", role: .destructive) { dl.deleteAll() }
            } label: { Label("Manage", systemImage: "ellipsis.circle") }
            .disabled(dl.records.isEmpty)
        }
    }

    private func isFailed(_ r: DownloadRecord) -> Bool {
        if case .failed = r.state { return true }
        return false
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
                .spoilerBlur(record.item)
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
                    case .queued:
                        if let retry = DownloadStatusText.retrying(record) { Text(retry).foregroundStyle(.orange) }
                        else { Text("Waiting…") }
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
        .contentShape(Rectangle())
        .overlay {
            // Click anywhere but the buttons: open the show (or film) page.
            NavigationLink(value: record.item) { Color.clear }
                .buttonStyle(.plain)
                .padding(.trailing, 110)
        }
        .help(record.item.isEpisode ? "Open the show" : "Open the film")
    }
}

/// A show's download settings from the Downloads page (loads its seasons first).
struct ShowSyncSettingsSheet: View {
    let series: BaseItem
    @State private var seasons: [BaseItem]?

    var body: some View {
        Group {
            if let seasons {
                MacSyncSheet(series: series, seasons: seasons, preselected: [])
            } else {
                ProgressView().frame(width: 520, height: 300)
            }
        }
        .task { seasons = (try? await Session.shared.client?.seasons(seriesId: series.id)) ?? [] }
    }
}
