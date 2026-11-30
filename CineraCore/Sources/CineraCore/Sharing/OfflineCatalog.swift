import Foundation

/// Everything watchable without the Jellyfin server: this device's downloads
/// plus (on iPhone/iPad) titles shared from the Mac. Local copies win.
@MainActor
public enum OfflineCatalog {
    public static var movies: [BaseItem] {
        var out = DownloadManager.shared.downloadedMovies.filter(\.isComplete).map(\.item)
        #if os(iOS)
        let have = Set(out.map(\.id))
        out += remoteTitles.filter { ($0.isMovie || $0.type == .video) && !have.contains($0.id) }
        #endif
        return out
    }

    public static var series: [BaseItem] {
        var out = DownloadManager.shared.downloadedSeries
        #if os(iOS)
        let have = Set(out.map(\.id))
        let remote = ShareClient.shared.library
        let ids = Set(remoteTitles.compactMap(\.seriesId)).subtracting(have)
        for id in ids {
            if let c = remote?.containers.first(where: { $0.id == id }) { out.append(c) }
            else if let e = remoteTitles.first(where: { $0.seriesId == id }) {
                out.append(BaseItem(id: id, name: e.seriesName, type: .series))
            }
        }
        out.sort { ($0.name ?? "") < ($1.name ?? "") }
        #endif
        return out
    }

    public static func episodes(forSeries id: String) -> [BaseItem] {
        var out = DownloadManager.shared.episodes(forSeries: id).filter(\.isComplete).map(\.item)
        #if os(iOS)
        let have = Set(out.map(\.id))
        out += remoteTitles.filter { $0.seriesId == id && !have.contains($0.id) }
        out.sort { ($0.parentIndexNumber ?? 0, $0.indexNumber ?? 0) < ($1.parentIndexNumber ?? 0, $1.indexNumber ?? 0) }
        #endif
        return out
    }

    public static func container(_ id: String) -> BaseItem? {
        if let c = DownloadManager.shared.containers[id] { return c }
        #if os(iOS)
        return ShareClient.shared.library?.containers.first { $0.id == id }
        #else
        return nil
        #endif
    }

    /// Shared from the Mac (and not on this device).
    public static func isRemote(_ id: String) -> Bool {
        #if os(iOS)
        return !DownloadManager.shared.isDownloaded(id) && ShareClient.shared.titles[id] != nil
        #else
        return false
        #endif
    }

    #if os(iOS)
    /// Titles on the Mac, with watch progress made on this device applied.
    private static var remoteTitles: [BaseItem] {
        guard ShareClient.shared.isConnected else { return [] }
        let local = DownloadManager.shared.watchState
        return (ShareClient.shared.library?.titles ?? []).map { t in
            var item = t.item
            if let ud = local[item.id] {
                var merged = item.userData ?? UserItemData()
                merged.playbackPositionTicks = ud.playbackPositionTicks
                merged.played = ud.played ?? merged.played
                if let rt = item.runtime, rt > 0, ud.played != true, let ticks = ud.playbackPositionTicks {
                    merged.playedPercentage = Double(ticks) / 10_000_000 / rt * 100
                } else if ud.played == true { merged.playedPercentage = nil }
                item.userData = merged
            }
            return item
        }
    }
    #endif

    /// Downloaded (or Mac-shared) episodes after this one, in order.
    public static func episodes(after item: BaseItem, limit: Int) -> [BaseItem] {
        guard let sid = item.seriesId else { return [] }
        let eps = episodes(forSeries: sid)
        guard let i = eps.firstIndex(where: { $0.id == item.id }) else { return [] }
        return Array(eps.dropFirst(i + 1).prefix(limit))
    }

    public static func nextEpisode(after item: BaseItem) -> BaseItem? {
        guard let sid = item.seriesId else { return nil }
        let eps = episodes(forSeries: sid)
        guard let i = eps.firstIndex(where: { $0.id == item.id }), i + 1 < eps.count else { return nil }
        return eps[i + 1]
    }
}
