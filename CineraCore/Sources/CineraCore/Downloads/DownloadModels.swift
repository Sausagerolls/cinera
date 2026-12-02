import Foundation

/// Download quality. Original keeps the file as-is when this device can play
/// it; otherwise the server converts it to MP4 at a high bitrate.
public enum DownloadQuality: Int, CaseIterable, Identifiable, Codable, Sendable {
    case original = 0
    case high = 20_000_000
    case good = 10_000_000
    case standard = 6_000_000
    case small = 3_000_000
    case tiny = 1_500_000

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .original: return "Original"
        case .high: return "High · 20 Mbps"
        case .good: return "Good · 10 Mbps"
        case .standard: return "1080p · 6 Mbps"
        case .small: return "720p · 3 Mbps"
        case .tiny: return "480p · 1.5 Mbps"
        }
    }

    public var shortLabel: String {
        switch self {
        case .original: return "Original"
        case .high: return "20 Mbps"
        case .good: return "10 Mbps"
        case .standard: return "6 Mbps"
        case .small: return "3 Mbps"
        case .tiny: return "1.5 Mbps"
        }
    }

    /// Picture width limit (nil = keep the source resolution).
    public var maxWidth: Int? {
        switch self {
        case .tiny: return 854      // 480p
        case .small: return 1280    // 720p
        case .standard: return 1920 // 1080p
        default: return nil
        }
    }

    /// Small qualities use stereo audio so the bitrate goes on the picture.
    public var stereo: Bool { self == .tiny || self == .small || self == .standard }

    /// Estimated size for a title, in bytes.
    public func estimatedSize(for item: BaseItem) -> Int64 {
        let seconds = item.runtime ?? 45 * 60
        if self == .original {
            if let size = item.mediaSources?.first?.size, size > 0 { return size }
            if let br = item.mediaSources?.first?.bitrate { return Int64(Double(br) / 8 * seconds) }
            return Int64(Double(15_000_000) / 8 * seconds)
        }
        // The bitrate covers video and audio together; a source that's
        // already smaller than the cap stays about its own size.
        var bitrate = Double(rawValue)
        if let src = item.mediaSources?.first?.bitrate, src > 0 { bitrate = min(bitrate, Double(src)) }
        return Int64(bitrate / 8 * seconds)
    }
}

public enum DownloadState: Codable, Sendable, Equatable {
    case queued
    case preparing
    case downloading
    case paused
    case completed
    case failed(String)

    public var isActive: Bool {
        switch self {
        case .queued, .preparing, .downloading: return true
        default: return false
        }
    }
}

public struct LocalSubtitle: Codable, Sendable, Hashable {
    public var streamIndex: Int
    public var label: String
    public var language: String?
    public var isForced: Bool
    public var fileName: String
}

/// One downloaded (or downloading) film or episode.
public struct DownloadRecord: Codable, Sendable, Identifiable {
    public var id: String { item.id }
    public var item: BaseItem
    public var quality: DownloadQuality
    public var state: DownloadState
    public var progress: Double
    public var bytesWritten: Int64
    public var bytesExpected: Int64
    public var fileName: String?
    public var subtitles: [LocalSubtitle]
    /// ImageType raw value → file name.
    public var artwork: [String: String]
    public var addedAt: Date
    /// Added by a sync rule rather than by hand (rules may remove it).
    public var fromRule: Bool
    /// The system is holding the transfer until a suitable network appears.
    public var waitingForNetwork: Bool? = nil
    /// Which download folder holds this title's files: a `DownloadFolder`
    /// id, `DownloadFolder.appId` for inside Cinera, nil for older records.
    public var folderId: String? = nil
    /// Intro, credits and recap timings, for skip buttons offline.
    public var segments: [MediaSegment]? = nil
    /// Converted by the server while downloading (its reported size is
    /// the original file's, so it's ignored).
    public var isConverted: Bool? = nil
    /// Automatic retries used after temporary failures (server or network).
    public var retryCount: Int? = nil
    /// When the next automatic retry is due (the download waits until then).
    public var retryAt: Date? = nil
    /// Why the last attempt failed, in plain words.
    public var lastError: String? = nil

    public var seriesId: String? { item.seriesId }
    public var isComplete: Bool { state == .completed }
}

/// How much of a show to sync.
public enum SyncScope: Sendable, Equatable {
    /// Every episode of the show.
    case series
    /// Chosen seasons.
    case seasons([String])
    /// Chosen episodes.
    case episodes([BaseItem])
}

public struct SyncRequest: Sendable {
    public var seriesId: String
    public var scope: SyncScope
    public var unwatchedOnly: Bool
    /// Only the next N unwatched episodes (nil = no limit).
    public var limit: Int?
    public var quality: DownloadQuality
    /// Keep this show in sync: download new episodes as they arrive and
    /// remove watched ones. Pro.
    public var keepSynced: Bool

    public init(seriesId: String, scope: SyncScope, unwatchedOnly: Bool = false, limit: Int? = nil,
                quality: DownloadQuality, keepSynced: Bool = false) {
        self.seriesId = seriesId
        self.scope = scope
        self.unwatchedOnly = unwatchedOnly
        self.limit = limit
        self.quality = quality
        self.keepSynced = keepSynced
    }
}

/// A saved "keep synced" rule for a show (Smart Sync).
public struct SyncRule: Codable, Sendable, Identifiable, Equatable {
    public var id: String { seriesId }
    public var seriesId: String
    public var seriesName: String
    /// nil = every season.
    public var seasonIds: [String]?
    public var unwatchedOnly: Bool
    public var limit: Int?
    public var quality: DownloadQuality
    public var deleteWatched: Bool

    public var summary: String {
        var s: String
        if let limit { s = "Next \(limit) unwatched" }
        else if unwatchedOnly { s = "All unwatched" }
        else { s = "All episodes" }
        if let seasonIds { s += " · \(seasonIds.count) season\(seasonIds.count == 1 ? "" : "s")" }
        if deleteWatched { s += " · removes watched" }
        return s
    }
}

public extension Int64 {
    var byteString: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}

/// A folder downloads can be stored in (Mac: e.g. an external drive).
public struct DownloadFolder: Codable, Sendable, Identifiable, Hashable {
    /// Id used for Cinera's own storage.
    public static let appId = "app"
    public var id: String
    public var name: String
    public var bookmark: Data
}
