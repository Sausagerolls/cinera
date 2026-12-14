import SwiftUI

/// Thin progress bar for partially watched items.
public struct WatchProgressBar: View {
    let progress: Double
    public init(_ progress: Double) { self.progress = progress }
    public var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(Color.cineraAccent).frame(width: max(g.size.width * progress, 4))
            }
        }
        .frame(height: 4)
    }
}

/// Small pill, e.g. "4K", "Dolby Vision", "5.1".
public struct QualityBadge: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .foregroundStyle(.secondary)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(.secondary.opacity(0.6), lineWidth: 1))
    }
}

/// Top-right corner marker: watched tick, unwatched count or downloaded.
public extension EnvironmentValues {
    /// Rows of downloads: a show's badge counts its downloaded episodes
    /// instead of its unwatched ones.
    @Entry var badgeCountsDownloads = false
}

public struct CornerBadge: View {
    let item: BaseItem
    @Environment(\.badgeCountsDownloads) private var countsDownloads
    public init(_ item: BaseItem) { self.item = item }

    public var body: some View {
        let dl = DownloadManager.shared
        if countsDownloads && item.isSeries {
            let n = dl.downloadedCount(forSeries: item.id)
            if n > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 9, weight: .heavy))
                    Text("\(n)")
                        .font(.caption2.weight(.heavy))
                        .monospacedDigit()
                }
                .padding(.horizontal, 6)
                .frame(minWidth: 20, minHeight: 20)
                .background(Color.cineraAccent, in: Capsule())
                .foregroundStyle(Color.onCineraAccent)
                .accessibilityLabel("\(n) episode\(n == 1 ? "" : "s") downloaded")
                .padding(6)
            }
        } else {
            standard(dl)
        }
    }

    private func standard(_ dl: DownloadManager) -> some View {
        HStack(spacing: 4) {
            if dl.isDownloaded(item.id) || (item.isSeries && dl.downloadedCount(forSeries: item.id) > 0) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white, .black.opacity(0.55))
            }
            if item.isPlayed {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.onCineraAccent, Color.cineraAccent)
            } else if let n = (Connectivity.shared.isOffline && item.isSeries ? dl.unwatchedDownloadedCount(forSeries: item.id) : item.unplayedCount),
                      n > 0, item.isSeries || item.isSeason {
                Text("\(n)")
                    .font(.caption2.weight(.heavy))
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(Color.cineraAccent, in: Capsule())
                    .foregroundStyle(Color.onCineraAccent)
            }
        }
        .padding(6)
    }
}

/// 2:3 poster with title and year.
public struct PosterCard: View {
    let item: BaseItem
    let width: CGFloat
    let showsTitle: Bool

    public init(_ item: BaseItem, width: CGFloat = 130, showsTitle: Bool = true) {
        self.item = item
        self.width = width
        self.showsTitle = showsTitle
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ArtworkImage(item.imageURL(.primary, width: Int(width * 3)), placeholderIcon: item.isSeries ? "tv" : "film",
                         maxPixel: Int(width * 3))
                .frame(width: width, height: width * 1.5)
                .overlay(alignment: .bottom) {
                    if let p = item.progress {
                        WatchProgressBar(p).padding(.horizontal, 8).padding(.bottom, 8)
                    }
                }
                .overlay(alignment: .topTrailing) { CornerBadge(item) }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.cineraStroke, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
            if showsTitle {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Fmt.title(item))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let sub = item.isEpisode ? item.episodeCode : Fmt.years(item) {
                        Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(width: width, alignment: .leading)
            }
        }
        .contentShape(Rectangle())
    }
}

/// 16:9 card for continue watching, next up and episodes.
public struct LandscapeCard: View {
    let item: BaseItem
    let width: CGFloat
    let showsCaption: Bool

    public init(_ item: BaseItem, width: CGFloat = 260, showsCaption: Bool = true) {
        self.item = item
        self.width = width
        self.showsCaption = showsCaption
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ArtworkImage(item.imageURL(.thumb, width: Int(width * 2.5)), maxPixel: Int(width * 2.5))
                .spoilerBlur(item)
                .frame(width: width, height: width * 9 / 16)
                .clipped()
                .overlay {
                    LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 6) {
                        if let rem = Fmt.remaining(item) {
                            Text(rem).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
                        }
                        if let p = item.progress { WatchProgressBar(p) }
                    }
                    .padding(10)
                }
                .overlay(alignment: .topTrailing) { CornerBadge(item) }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cineraStroke, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
            if showsCaption { LandscapeCardCaption(item, width: width) }
        }
        .contentShape(Rectangle())
    }
}

/// Title and subtitle shown under a landscape card.
public struct LandscapeCardCaption: View {
    let item: BaseItem
    let width: CGFloat
    public init(_ item: BaseItem, width: CGFloat) { self.item = item; self.width = width }
    public var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(Fmt.title(item)).font(.subheadline.weight(.semibold)).lineLimit(1)
            if let sub = Fmt.subtitle(item), !sub.isEmpty {
                Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Live download state for a title: progress ring, tick, or nothing.
public struct DownloadStateIcon: View {
    let itemId: String
    public init(_ itemId: String) { self.itemId = itemId }

    public var body: some View {
        let r = DownloadManager.shared.record(for: itemId)
        Group {
            switch r?.state {
            case .completed:
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.cineraAccent)
            case .downloading, .preparing:
                ProgressRing(progress: r?.progress ?? 0)
            case .queued:
                Image(systemName: "clock").foregroundStyle(.secondary)
            case .paused:
                Image(systemName: "pause.circle").foregroundStyle(.secondary)
            case .failed:
                Image(systemName: "exclamationmark.circle").foregroundStyle(.red)
            case nil:
                EmptyView()
            }
        }
    }
}

public struct ProgressRing: View {
    let progress: Double
    public init(progress: Double) { self.progress = progress }
    public var body: some View {
        ZStack {
            Circle().stroke(.secondary.opacity(0.3), lineWidth: 2.5)
            Circle().trim(from: 0, to: max(progress, 0.03))
                .stroke(Color.cineraAccent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.4), value: progress)
        }
        .frame(width: 18, height: 18)
    }
}

/// Header + horizontally scrolling content.
public struct Rail<Content: View>: View {
    let title: String
    let content: Content
    let horizontalPadding: CGFloat

    public init(_ title: String, horizontalPadding: CGFloat = 20, @ViewBuilder content: () -> Content) {
        self.title = title
        self.horizontalPadding = horizontalPadding
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).sectionTitleStyle().padding(.horizontal, horizontalPadding)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) { content }
                    .padding(.horizontal, horizontalPadding)
                    .padding(.vertical, 4)
            }
            .scrollClipDisabled()
        }
    }
}

/// Video quality, audio languages and formats, subtitles and file details,
/// as a quiet two-column list. Empty when the server sent no stream info.
public struct MediaInfoList: View {
    let item: BaseItem
    var labelWidth: CGFloat
    var font: Font
    public init(item: BaseItem, labelWidth: CGFloat = 96, font: Font = .footnote) {
        self.item = item; self.labelWidth = labelWidth; self.font = font
    }
    public var body: some View {
        let rows = item.mediaInfoRows
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(rows, id: \.0) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.0).foregroundStyle(.secondary).frame(width: labelWidth, alignment: .leading)
                        Text(row.1).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(font)
                }
            }
            .textSelection(.enabled)
        }
    }
}
