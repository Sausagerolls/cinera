import Foundation

public struct SubtitleCue: Sendable, Equatable {
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String
}

/// A parsed text subtitle track with fast lookup by time.
public struct SubtitleDocument: Sendable {
    public let cues: [SubtitleCue]

    public init(cues: [SubtitleCue]) {
        self.cues = cues.sorted { $0.start < $1.start }
    }

    /// Cues showing at `time` joined by newline (overlapping cues stack).
    public func text(at time: TimeInterval) -> String? {
        // Binary search for the last cue starting at or before `time`.
        var lo = 0, hi = cues.count - 1, found = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if cues[mid].start <= time { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        guard found >= 0 else { return nil }
        var lines: [String] = []
        var i = found
        // Look back a few cues for long overlapping ones.
        while i >= 0 && found - i < 8 {
            let c = cues[i]
            if c.start <= time && time < c.end { lines.insert(c.text, at: 0) }
            i -= 1
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Parses WebVTT or SRT (the two text formats the server delivers).
    public static func parse(_ raw: String) -> SubtitleDocument {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var cues: [SubtitleCue] = []
        for block in text.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timingIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[timingIndex].components(separatedBy: "-->")
            guard parts.count == 2,
                  let start = timestamp(parts[0]),
                  let end = timestamp(parts[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? "")
            else { continue }
            let body = lines[(timingIndex + 1)...].joined(separator: "\n")
            let clean = stripTags(body)
            if !clean.isEmpty { cues.append(SubtitleCue(start: start, end: end, text: clean)) }
        }
        return SubtitleDocument(cues: cues)
    }

    static func timestamp(_ s: String) -> TimeInterval? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let comps = t.split(separator: ":").map(String.init)
        guard (2...3).contains(comps.count) else { return nil }
        var total = 0.0
        for c in comps { guard let v = Double(c) else { return nil }; total = total * 60 + v }
        return total
    }

    /// Removes <i>, <b>, {\an8}, <c.colour> and similar markup.
    static func stripTags(_ s: String) -> String {
        var out = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: "\\{\\\\[^}]*\\}", with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A subtitle choice offered in the player.
public struct SubtitleOption: Identifiable, Hashable, Sendable {
    public var id: Int { streamIndex }
    public let streamIndex: Int
    public let label: String
    public let language: String?
    public let isForced: Bool
    /// Text subtitles render in the overlay; image ones must be burned in.
    public let isText: Bool
    /// Remote URL or local file.
    public let url: URL?
}

// MARK: - Trickplay

/// Scrubbing thumbnails from Jellyfin's trickplay tile sheets.
public struct TrickplayProvider: Sendable {
    public let info: TrickplayInfo
    let itemId: String
    let sourceId: String
    let client: JellyfinClient

    public init?(item: BaseItem, sourceId: String, client: JellyfinClient) {
        guard let bySource = item.trickplay?[sourceId] ?? item.trickplay?.values.first,
              // Prefer the smallest sheet ≥ 240px wide: sharp enough, light to load.
              let best = bySource.values.sorted(by: { $0.width < $1.width }).first(where: { $0.width >= 240 })
                ?? bySource.values.max(by: { $0.width < $1.width })
        else { return nil }
        self.info = best
        self.itemId = item.id
        self.sourceId = sourceId
        self.client = client
    }

    /// Tile sheet URL plus the thumbnail's rect inside it (in pixels).
    public func thumbnail(at time: TimeInterval) -> (url: URL, rect: CGRect)? {
        guard info.interval > 0 else { return nil }
        let n = min(max(Int(time * 1000) / info.interval, 0), max(info.thumbnailCount - 1, 0))
        let perSheet = info.tileWidth * info.tileHeight
        let sheet = n / perSheet
        let inSheet = n % perSheet
        let col = inSheet % info.tileWidth
        let row = inSheet / info.tileWidth
        guard let url = client.trickplayTileURL(itemId: itemId, sourceId: sourceId, width: info.width, index: sheet)
        else { return nil }
        return (url, CGRect(x: col * info.width, y: row * info.height, width: info.width, height: info.height))
    }
}
