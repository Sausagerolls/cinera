import Foundation

public enum Fmt {
    /// "1h 52m", "48m".
    public static func runtime(_ seconds: TimeInterval?) -> String? {
        guard let s = seconds, s > 0 else { return nil }
        let m = Int(s / 60) % 60, h = Int(s / 3600)
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        return "\(max(m, 1))m"
    }

    /// "32m left".
    public static func remaining(_ item: BaseItem) -> String? {
        guard let rt = item.runtime, item.progress != nil else { return nil }
        return runtime(rt - item.resumePosition).map { "\($0) left" }
    }

    /// Player clock: "1:02:03" or "12:03".
    public static func clock(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "0:00" }
        let t = Int(max(seconds, 0))
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "2019", or "2008 – 2013" for ended shows, "2019 – " for continuing ones.
    public static func years(_ item: BaseItem) -> String? {
        guard let y = item.productionYear else { return nil }
        guard item.isSeries else { return String(y) }
        if item.status == "Continuing" { return "\(y) – Present" }
        if let end = item.endDate.map({ Calendar.current.component(.year, from: $0) }), end != y { return "\(y) – \(end)" }
        return String(y)
    }

    public static func airDate(_ date: Date?) -> String? {
        date.map { $0.formatted(date: .abbreviated, time: .omitted) }
    }

    /// Small caption line under a card title.
    public static func subtitle(_ item: BaseItem) -> String? {
        switch item.type {
        case .episode:
            return [item.episodeCode, item.name].compactMap { $0 }.joined(separator: " · ")
        case .series:
            if let n = item.childCount { return "\(n) Season\(n == 1 ? "" : "s")" }
            return years(item)
        default:
            return years(item)
        }
    }

    /// The bold title for a card (series name for episodes).
    public static func title(_ item: BaseItem) -> String {
        item.isEpisode ? (item.seriesName ?? item.displayName) : item.displayName
    }

    /// "2019 · 15 · 1h 52m".
    public static func metaLine(_ item: BaseItem) -> String {
        var parts: [String] = []
        if let y = years(item) { parts.append(y) }
        if let r = item.officialRating { parts.append(r) }
        if !item.isSeries, let rt = runtime(item.runtime) { parts.append(rt) }
        if let g = item.genres?.prefix(2), !g.isEmpty { parts.append(g.joined(separator: ", ")) }
        return parts.joined(separator: "  ·  ")
    }
}
