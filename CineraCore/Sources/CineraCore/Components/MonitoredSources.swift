import SwiftUI

/// A show or playlist that Smart Sync watches for new items.
public enum MonitoredSource: Identifiable {
    case show(SyncRule)
    case playlist(PlaylistSyncRule)

    public var id: String {
        switch self {
        case .show(let r): return "show-" + r.seriesId
        case .playlist(let r): return "playlist-" + r.playlistId
        }
    }

    public var name: String {
        switch self {
        case .show(let r): return r.seriesName
        case .playlist(let r): return r.name
        }
    }

    public var summary: String {
        switch self {
        case .show(let r): return r.summary
        case .playlist(let r): return r.summary
        }
    }

    /// What to open: the show's page or the playlist's.
    @MainActor public var item: BaseItem {
        switch self {
        case .show(let r): return DownloadManager.shared.containers[r.seriesId] ?? BaseItem(id: r.seriesId, name: r.seriesName, type: .series)
        case .playlist(let r): return BaseItem(id: r.playlistId, name: r.name, type: .playlist)
        }
    }

    @MainActor public func stop() {
        switch self {
        case .show(let r): DownloadManager.shared.removeRule(seriesId: r.seriesId)
        case .playlist(let r): DownloadManager.shared.removePlaylistRule(r.playlistId)
        }
    }

    /// Every monitored show and playlist, by name.
    @MainActor public static var all: [MonitoredSource] {
        let dl = DownloadManager.shared
        return (dl.rules.values.map { MonitoredSource.show($0) } + dl.playlistRules.values.map { .playlist($0) })
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

/// Row content for a monitored show or playlist: artwork, name, rule and
/// how much is downloaded.
public struct MonitoredSourceRow: View {
    let source: MonitoredSource
    private var dl: DownloadManager { DownloadManager.shared }

    public init(_ source: MonitoredSource) { self.source = source }

    public var body: some View {
        HStack(spacing: 12) {
            artwork
                .frame(width: 44, height: 66)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(source.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(kind).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                }
                Label(source.summary, systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption).foregroundStyle(Color.cineraAccent).lineLimit(2)
                Text(counts).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var kind: String {
        if case .show = source { return "Show" }
        return "Playlist"
    }

    private var counts: String {
        let done: Int, active: Int
        switch source {
        case .show(let r):
            done = dl.downloadedCount(forSeries: r.seriesId)
            active = dl.episodes(forSeries: r.seriesId).filter { $0.state.isActive }.count
        case .playlist(let r):
            done = dl.downloadedCount(forPlaylist: r.playlistId)
            active = dl.activeCount(forPlaylist: r.playlistId)
        }
        var s = "\(done) downloaded"
        if active > 0 { s += " \u{00B7} \(active) downloading" }
        return s
    }

    @ViewBuilder
    private var artwork: some View {
        switch source {
        case .show(let r):
            if let url = dl.localArtwork(for: r.seriesId, type: .primary), FileManager.default.fileExists(atPath: url.path) {
                ArtworkImage(url, placeholderIcon: "tv", maxPixel: 200)
            } else {
                ArtworkImage(Session.shared.client?.imageURL(itemId: r.seriesId, type: .primary, tag: nil, width: 200),
                             placeholderIcon: "tv", maxPixel: 200)
            }
        case .playlist(let r):
            ArtworkImage(Session.shared.client?.imageURL(itemId: r.playlistId, type: .primary, tag: nil, width: 200),
                         placeholderIcon: "music.note.list", maxPixel: 200)
        }
    }
}

/// Header line: when Smart Sync last checked, and a button to check now.
public struct MonitoredHeader: View {
    private var dl: DownloadManager { DownloadManager.shared }
    public init() {}

    public var body: some View {
        HStack(spacing: 8) {
            if dl.isCheckingRules {
                ProgressView().controlSize(.small)
                Text("Checking for new episodes\u{2026}")
            } else if let last = dl.lastRulesCheck {
                Text("Checked \(last.formatted(.relative(presentation: .named)))")
            }
            Spacer()
            Button("Check Now") { Task { await dl.applyRules() } }
                .disabled(dl.isCheckingRules || Connectivity.shared.isOffline || !ProStore.shared.isPro)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}
