import SwiftUI

/// A song or audiobook in a mixed playlist: shown so the playlist reads
/// as it does elsewhere, but dimmed and skipped (Cinera plays video).
public struct AudioEntryRow: View {
    let item: BaseItem
    public init(item: BaseItem) { self.item = item }

    public var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.secondary.opacity(0.12))
                Image(systemName: "music.note").foregroundStyle(.secondary)
            }
            .frame(width: 112, height: 63)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
        }
        .opacity(0.55)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Skipped. Cinera plays video only.")
    }

    private var detail: String {
        let kind = item.type == .audioBook ? "Audiobook" : "Song"
        return [kind, item.seriesName ?? item.channelName, "skipped in Cinera"].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }
}

/// "5 videos · 1 h 40 m · 3 songs skipped".
public enum PlaylistSummary {
    public static func text(_ items: [BaseItem]) -> String {
        let videos = items.filter(\.isPlayable)
        let audio = items.filter(\.isAudio).count
        var parts = ["\(videos.count) \(videos.count == 1 ? "video" : "videos")"]
        if let r = Fmt.runtime(videos.compactMap(\.runtime).reduce(0, +)) { parts.append(r) }
        if audio > 0 { parts.append("\(audio) \(audio == 1 ? "song" : "songs") skipped") }
        return parts.joined(separator: " \u{00B7} ")
    }
}
