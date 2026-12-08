import CineraCore
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WidgetKit

/// Writes Continue Watching and Next Up for the widgets (into the shared
/// app-group folder, with small thumbnails) and asks them to refresh.
@MainActor
enum WidgetPublisher {
    private static var lastKey: String?
    private static var task: Task<Void, Never>?

    /// Changes when anything the widgets show changes.
    static var key: String {
        let ids = items().prefix(8).map { "\($0.0.id):\(Int(($0.0.progress ?? 0) * 100))" }
        return "\(Session.shared.current?.id ?? "-")|\(Connectivity.shared.isOffline)|" + ids.joined(separator: ",")
    }

    /// What to show: the server's Continue Watching and Next Up, or offline,
    /// what's downloaded (part-watched first, then the next unwatched
    /// episode of each show and unwatched films).
    private static func items() -> [(BaseItem, Bool)] {
        var seen = Set<String>()
        var out: [(BaseItem, Bool)] = []
        if Connectivity.shared.isOffline {
            let dl = DownloadManager.shared
            let done = dl.records.values.filter(\.isComplete).map(\.item)
            let started = done.filter { $0.progress != nil }
                .sorted { ($0.userData?.lastPlayedDate ?? .distantPast) > ($1.userData?.lastPlayedDate ?? .distantPast) }
            for i in started where seen.insert(i.seriesId ?? i.id).inserted { out.append((i, false)) }
            let unwatched = done.filter { !$0.isPlayed && $0.progress == nil }
                .sorted { a, b in
                    if a.seriesId != b.seriesId { return (a.userData?.lastPlayedDate ?? .distantPast) > (b.userData?.lastPlayedDate ?? .distantPast) }
                    return (a.parentIndexNumber ?? 0, a.indexNumber ?? 0) < (b.parentIndexNumber ?? 0, b.indexNumber ?? 0)
                }
            for i in unwatched where seen.insert(i.seriesId ?? i.id).inserted { out.append((i, true)) }
            return out
        }
        let lib = LibraryStore.shared
        for i in lib.continueWatching where seen.insert(i.seriesId ?? i.id).inserted { out.append((i, false)) }
        for i in lib.nextUp where seen.insert(i.seriesId ?? i.id).inserted { out.append((i, true)) }
        return out
    }

    static func publish() {
        let k = key
        guard k != lastKey else { return }
        lastKey = k
        task?.cancel()
        task = Task { await write() }
    }

    private static func write() async {
        guard let folder = WidgetSnapshot.folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard Session.shared.current != nil || Session.shared.browsingDownloads else {
            WidgetSnapshot(updated: Date(), signedIn: false, entries: []).save()
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        let items = Array(items().prefix(6))

        var entries: [WidgetSnapshot.Entry] = []
        var keep = Set<String>(["snapshot.json"])
        for (item, isNext) in items {
            if Task.isCancelled { return }
            let name = "\(item.id).jpg"
            let file = folder.appendingPathComponent(name)
            var saved = FileManager.default.fileExists(atPath: file.path)
            if !saved, let url = thumbURL(item), let cg = await ImageLoader.shared.image(for: url, maxPixel: 480) {
                saved = writeJPEG(cg, to: file)
            }
            if saved { keep.insert(name) }
            entries.append(.init(id: item.id, title: item.isEpisode ? (item.seriesName ?? item.displayName) : Fmt.title(item),
                                 subtitle: item.isEpisode ? [item.episodeCode, item.displayName].compactMap { $0 }.joined(separator: " \u{00B7} ") : Fmt.subtitle(item),
                                 progress: item.progress, image: saved ? name : nil, isNext: isNext))
        }
        WidgetSnapshot(updated: Date(), signedIn: true, entries: entries).save()
        // Thumbnails for titles no longer shown.
        for f in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !keep.contains(f) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(f))
        }
        WidgetCenter.shared.reloadAllTimelines()
        DebugLog.write("[Widgets] published \(entries.count)")
    }

    /// Spoiler protection carries over: no episode still if it's hidden.
    private static func thumbURL(_ item: BaseItem) -> URL? {
        if item.isEpisode {
            if DisplayPreferences.shared.hides(item) { return item.imageURL(.backdrop, width: 480) }
            return item.episodeStillURL(width: 480)
        }
        return item.imageURL(.thumb, width: 480) ?? item.imageURL(.backdrop, width: 480)
    }

    private static func writeJPEG(_ image: CGImage, to url: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }
}
