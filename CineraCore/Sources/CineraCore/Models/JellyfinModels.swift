import Foundation

// MARK: - Coding

/// Jellyfin speaks PascalCase JSON. Swift code uses camelCase. These coders
/// convert between the two by lower/upper-casing the first character of every
/// key, so models need no hand-written CodingKeys.
///
/// Note: the strategy does not touch `[String: X]` dictionary keys, so
/// `ImageTags` keeps Jellyfin's "Primary", "Thumb"… (see `BaseItem.tag(_:)`).
public enum JellyfinCoding {
    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .custom { keys in
            let raw = keys.last!.stringValue
            return AnyKey(raw.prefix(1).lowercased() + raw.dropFirst())
        }
        d.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            if let date = JellyfinDate.parse(s) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Bad date \(s)"))
        }
        return d
    }()

    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .custom { keys in
            let raw = keys.last!.stringValue
            return AnyKey(raw.prefix(1).uppercased() + raw.dropFirst())
        }
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(JellyfinDate.format(date))
        }
        return e
    }()

    struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }
}

enum JellyfinDate {
    nonisolated(unsafe) private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ s: String) -> Date? {
        // Jellyfin sends 7 fractional digits ("2024-01-02T03:04:05.1234567Z"),
        // which ISO8601DateFormatter rejects. Trim to milliseconds first.
        var t = s
        if let dot = t.firstIndex(of: ".") {
            let afterDot = t[t.index(after: dot)...]
            let digits = afterDot.prefix { $0.isNumber }
            let rest = afterDot.dropFirst(digits.count)
            t = String(t[..<dot]) + "." + String(digits.prefix(3)) + (rest.isEmpty ? "Z" : String(rest))
        } else if !t.hasSuffix("Z") && !t.contains("+") {
            t += "Z"
        }
        return withFraction.date(from: t) ?? plain.date(from: t)
    }

    static func format(_ d: Date) -> String { withFraction.string(from: d) }
}

// MARK: - Items

public enum ItemKind: String, Codable, Sendable {
    case movie = "Movie"
    case series = "Series"
    case season = "Season"
    case episode = "Episode"
    case boxSet = "BoxSet"
    case video = "Video"
    case folder = "Folder"
    case collectionFolder = "CollectionFolder"
    case userView = "UserView"
    case person = "Person"
    case playlist = "Playlist"
    case trailer = "Trailer"
    case tvChannel = "TvChannel"
    case audio = "Audio"
    case musicVideo = "MusicVideo"
    case audioBook = "AudioBook"
    case program = "Program"
    case recording = "Recording"
    case unknown

    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        self = ItemKind(rawValue: s) ?? .unknown
    }
}

public enum ImageType: String, Sendable {
    case primary, backdrop, thumb, logo, banner

    /// Path component used in image URLs.
    public var path: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

public struct UserItemData: Codable, Hashable, Sendable {
    public var playedPercentage: Double?
    public var playbackPositionTicks: Int64?
    public var playCount: Int?
    public var isFavorite: Bool?
    public var played: Bool?
    public var unplayedItemCount: Int?
    public var lastPlayedDate: Date?

    public init() {}
}

public struct NameIdPair: Codable, Hashable, Sendable {
    public var name: String?
    public var id: String?
}

public struct Person: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String?
    public var role: String?
    public var type: String?
    public var primaryImageTag: String?
}

public struct RemoteTrailer: Codable, Hashable, Sendable {
    public var url: String?
    public var name: String?
}

public struct Chapter: Codable, Hashable, Sendable {
    public var startPositionTicks: Int64?
    public var name: String?
    public var imageTag: String?
}

public extension Array where Element == Chapter {
    /// Intro, credits and recap taken from chapter names in the file
    /// ("Intro", "Opening", "OP", "Credits", "Ending", "ED", "Recap", "Preview"),
    /// for servers without intro detection.
    func segments(itemId: String, runtime: TimeInterval?) -> [MediaSegment] {
        let sorted = self.filter { $0.startPositionTicks != nil }.sorted { $0.startPositionTicks! < $1.startPositionTicks! }
        var out: [MediaSegment] = []
        for (i, c) in sorted.enumerated() {
            let n = (c.name ?? "").lowercased().trimmingCharacters(in: .whitespaces)
            let type: String?
            if ["intro", "opening", "op", "opening credits", "theme", "title sequence", "opening theme"].contains(n) || n.hasPrefix("intro") || n.hasPrefix("opening") { type = "Intro" }
            else if ["credits", "ending", "ed", "end credits", "closing credits", "outro", "end"].contains(n) || n.hasPrefix("credits") || n.hasPrefix("ending") || n.hasPrefix("end credits") { type = "Outro" }
            else if n == "recap" || n.hasPrefix("previously") || n.hasPrefix("recap") { type = "Recap" }
            else if n == "preview" || n.hasPrefix("next episode") || n.hasPrefix("preview") { type = "Preview" }
            else { type = nil }
            guard let type, let start = c.startPositionTicks else { continue }
            let end = i + 1 < sorted.count ? sorted[i + 1].startPositionTicks! : runtime.map { Int64($0 * 10_000_000) } ?? start
            guard end > start + 30_000_000 else { continue }   // at least 3 s
            out.append(MediaSegment(id: "\(itemId).chapter.\(i)", type: type, startTicks: start, endTicks: end))
        }
        return out
    }
}

public struct TrickplayInfo: Codable, Hashable, Sendable {
    public var width: Int
    public var height: Int
    public var tileWidth: Int
    public var tileHeight: Int
    public var thumbnailCount: Int
    /// Milliseconds between thumbnails.
    public var interval: Int
    public var bandwidth: Int?
}

public struct BaseItem: Codable, Identifiable, Sendable {
    public var id: String
    public var name: String?
    public var originalTitle: String?
    public var sortName: String?
    public var serverId: String?
    public var type: ItemKind?
    /// "Video", "Audio" (for playlists: what they hold).
    public var mediaType: String?
    public var collectionType: String?
    public var overview: String?
    public var taglines: [String]?
    public var productionYear: Int?
    public var premiereDate: Date?
    public var endDate: Date?
    public var dateCreated: Date?
    public var officialRating: String?
    public var communityRating: Double?
    public var criticRating: Double?
    public var runTimeTicks: Int64?
    public var genres: [String]?
    public var studios: [NameIdPair]?
    public var people: [Person]?
    public var status: String?

    public var seriesId: String?
    public var seriesName: String?
    public var seasonId: String?
    public var seasonName: String?
    public var indexNumber: Int?
    public var indexNumberEnd: Int?
    public var parentIndexNumber: Int?
    public var childCount: Int?
    public var recursiveItemCount: Int?
    public var parentId: String?

    public var imageTags: [String: String]?
    public var backdropImageTags: [String]?
    public var parentBackdropImageTags: [String]?
    public var parentBackdropItemId: String?
    public var parentThumbItemId: String?
    public var parentThumbImageTag: String?
    public var parentLogoItemId: String?
    public var parentLogoImageTag: String?
    public var seriesPrimaryImageTag: String?
    public var primaryImageAspectRatio: Double?

    public var userData: UserItemData?
    public var mediaSources: [MediaSource]?
    public var mediaStreams: [MediaStream]?
    public var chapters: [Chapter]?
    /// Keyed by media source id, then thumbnail width.
    public var trickplay: [String: [String: TrickplayInfo]]?
    public var width: Int?
    public var height: Int?
    public var isFolder: Bool?
    public var locationType: String?
    public var playlistItemId: String?
    public var providerIds: [String: String]?
    public var remoteTrailers: [RemoteTrailer]?
    public var localTrailerCount: Int?
    public var specialFeatureCount: Int?
    public var extraType: String?

    // Live TV
    public var channelNumber: String?
    public var channelId: String?
    public var channelName: String?
    public var channelPrimaryImageTag: String?
    public var startDate: Date?
    public var episodeTitle: String?
    public var timerId: String?
    public var seriesTimerId: String?
    public var isLive: Bool?
    public var isPremiere: Bool?
    public var productionLocations: [String]?

    public init(id: String, name: String? = nil, type: ItemKind? = nil) {
        self.id = id
        self.name = name
        self.type = type
    }
}

extension BaseItem: Hashable {
    /// Same title and same watch state. Comparing the watch state too lets
    /// SwiftUI redraw a row when it's marked watched (with id alone, views
    /// treated the updated item as unchanged and kept the old blur and tick).
    /// Hashing stays on id, which equal items always share.
    public static func == (lhs: BaseItem, rhs: BaseItem) -> Bool {
        lhs.id == rhs.id && lhs.userData == rhs.userData
    }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public extension BaseItem {
    var displayName: String { name ?? "Untitled" }
    var isMovie: Bool { type == .movie }
    var isSeries: Bool { type == .series }
    var isEpisode: Bool { type == .episode }
    var isSeason: Bool { type == .season }
    var isPlayable: Bool {
        type == .movie || type == .episode || type == .video || type == .trailer || type == .tvChannel
            || type == .recording || type == .musicVideo
    }
    /// A song or audiobook: Cinera plays video, so these are skipped.
    var isAudio: Bool { type == .audio || type == .audioBook || (mediaType == "Audio" && !isPlayable) }
    var isChannel: Bool { type == .tvChannel }

    /// Provider id ("Tmdb", "Imdb", "Tvdb") regardless of key case.
    func providerId(_ name: String) -> String? {
        providerIds?.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
    var isPerson: Bool { type == .person }
    var isCollection: Bool { type == .boxSet }

    var runtime: TimeInterval? { runTimeTicks.map { Double($0) / 10_000_000 } }
    var resumePosition: TimeInterval {
        Double(userData?.playbackPositionTicks ?? 0) / 10_000_000
    }
    var progress: Double? {
        guard let p = userData?.playedPercentage, p > 0, p < 100 else { return nil }
        return p / 100
    }
    var isPlayed: Bool { userData?.played ?? false }
    var isFavorite: Bool { userData?.isFavorite ?? false }
    var unplayedCount: Int? { userData?.unplayedItemCount }

    /// "S2 · E5" style code for episodes.
    var episodeCode: String? {
        guard isEpisode else { return nil }
        var parts: [String] = []
        if let s = parentIndexNumber { parts.append("S\(s)") }
        if let e = indexNumber {
            if let end = indexNumberEnd, end != e { parts.append("E\(e)–\(end)") } else { parts.append("E\(e)") }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var primaryVideoStream: MediaStream? {
        (mediaStreams ?? mediaSources?.first?.mediaStreams)?.first { $0.type == .video }
    }

    /// Badges such as 4K, HDR10, Dolby Vision, 5.1, Atmos.
    var qualityBadges: [String] {
        var out: [String] = []
        let streams = mediaSources?.first?.mediaStreams ?? mediaStreams ?? []
        if let v = streams.first(where: { $0.type == .video }) {
            if let r = v.resolutionLabel { out.append(r) }
            switch v.dynamicRange {
            case .dolbyVision: out.append("Dolby Vision")
            case .hdr10Plus: out.append("HDR10+")
            case .hdr10: out.append("HDR10")
            case .hlg: out.append("HLG")
            case .sdr: break
            }
        }
        if let a = streams.first(where: { $0.type == .audio && ($0.isDefault ?? false) }) ?? streams.first(where: { $0.type == .audio }) {
            let profile = (a.profile ?? "") + " " + (a.displayTitle ?? "")
            if profile.localizedCaseInsensitiveContains("atmos") { out.append("Atmos") }
            else if let ch = a.channels {
                if ch >= 8 { out.append("7.1") } else if ch >= 6 { out.append("5.1") }
            }
        }
        if streams.contains(where: { $0.type == .subtitle }) { out.append("CC") }
        return out
    }
}

public extension BaseItem {
    /// A navigable item for a cast/crew member.
    init(person p: Person) {
        self.init(id: p.id, name: p.name, type: .person)
        imageTags = p.primaryImageTag.map { ["Primary": $0] }
    }
}

// MARK: - Media

public enum MediaStreamType: String, Codable, Sendable {
    case video = "Video", audio = "Audio", subtitle = "Subtitle", embeddedImage = "EmbeddedImage", data = "Data", lyric = "Lyric", unknown
    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        self = MediaStreamType(rawValue: s) ?? .unknown
    }
}

public enum DynamicRange: Sendable { case sdr, hdr10, hdr10Plus, hlg, dolbyVision }

public struct MediaStream: Codable, Hashable, Sendable, Identifiable {
    public var index: Int
    public var type: MediaStreamType?
    public var codec: String?
    public var language: String?
    public var title: String?
    public var displayTitle: String?
    public var profile: String?
    public var isDefault: Bool?
    public var isForced: Bool?
    public var isExternal: Bool?
    public var isTextSubtitleStream: Bool?
    public var deliveryMethod: String?
    public var deliveryUrl: String?
    public var width: Int?
    public var height: Int?
    public var bitRate: Int?
    public var channels: Int?
    public var videoRange: String?
    public var videoRangeType: String?
    public var colorTransfer: String?
    public var realFrameRate: Double?

    public var id: Int { index }

    public var dynamicRange: DynamicRange {
        let t = (videoRangeType ?? videoRange ?? "").uppercased()
        if t.hasPrefix("DOVI") { return .dolbyVision }
        if t == "HDR10PLUS" { return .hdr10Plus }
        if t == "HDR10" || t == "HDR" { return .hdr10 }
        if t == "HLG" { return .hlg }
        return .sdr
    }

    public var label: String {
        if let d = displayTitle, !d.isEmpty { return d }
        if let t = title, !t.isEmpty { return t }
        if let l = language { return Locale.current.localizedString(forLanguageCode: l) ?? l }
        return "Track \(index)"
    }
}

public struct MediaSource: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String?
    public var path: String?
    public var container: String?
    public var size: Int64?
    public var bitrate: Int?
    public var runTimeTicks: Int64?
    public var supportsDirectPlay: Bool?
    public var supportsDirectStream: Bool?
    public var supportsTranscoding: Bool?
    public var transcodingUrl: String?
    public var transcodingSubProtocol: String?
    public var transcodingContainer: String?
    public var eTag: String?
    public var mediaStreams: [MediaStream]?
    public var defaultAudioStreamIndex: Int?
    public var defaultSubtitleStreamIndex: Int?
    /// Live TV: the tuner stream opened for this playback (close it after).
    public var liveStreamId: String?
    public var isInfiniteStream: Bool?

    public var audioStreams: [MediaStream] { (mediaStreams ?? []).filter { $0.type == .audio } }
    public var subtitleStreams: [MediaStream] { (mediaStreams ?? []).filter { $0.type == .subtitle } }
    public var videoStream: MediaStream? { (mediaStreams ?? []).first { $0.type == .video } }
}

public struct PlaybackInfoResponse: Codable, Sendable {
    public var mediaSources: [MediaSource]
    public var playSessionId: String?
    public var errorCode: String?
}

public struct MediaSegment: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var type: String          // Intro, Outro, Recap, Preview, Commercial
    public var startTicks: Int64
    public var endTicks: Int64

    public var start: TimeInterval { Double(startTicks) / 10_000_000 }
    public var end: TimeInterval { Double(endTicks) / 10_000_000 }

    public init(id: String, type: String, startTicks: Int64, endTicks: Int64) {
        self.id = id; self.type = type; self.startTicks = startTicks; self.endTicks = endTicks
    }

    public var skipLabel: String {
        switch type {
        case "Intro": return "Skip Intro"
        case "Outro": return "Skip Credits"
        case "Recap": return "Skip Recap"
        case "Preview": return "Skip Preview"
        case "Commercial": return "Skip Ad"
        default: return "Skip"
        }
    }
}

// MARK: - Responses

public struct ItemsResponse: Codable, Sendable {
    public var items: [BaseItem]
    public var totalRecordCount: Int?
}

public struct SegmentsResponse: Codable, Sendable {
    public var items: [MediaSegment]
}

public struct UserDto: Codable, Sendable {
    public var id: String
    public var name: String
    public var primaryImageTag: String?
}

public struct AuthenticationResult: Codable, Sendable {
    public var user: UserDto
    public var accessToken: String
    public var serverId: String?
}

public struct PublicSystemInfo: Codable, Sendable {
    public var serverName: String?
    public var version: String?
    public var id: String?
    public var startupWizardCompleted: Bool?
}

public struct QuickConnectResult: Codable, Sendable {
    public var authenticated: Bool
    public var secret: String
    public var code: String
}

// MARK: - Ticks

public extension TimeInterval {
    var ticks: Int64 { Int64(self * 10_000_000) }
}

/// A subtitle found by the server's subtitle providers.
public struct RemoteSubtitle: Decodable, Identifiable, Sendable, Hashable {
    public var id: String
    public var name: String?
    public var providerName: String?
    public var format: String?
    public var author: String?
    public var comment: String?
    public var downloadCount: Int?
    public var communityRating: Double?
    public var isHashMatch: Bool?
    public var hearingImpaired: Bool?
    public var aiTranslated: Bool?
    public var machineTranslated: Bool?
}

/// What the server is doing to a stream it converts (from /Sessions).
public struct TranscodingInfo: Decodable, Sendable, Hashable {
    public var audioCodec: String?
    public var videoCodec: String?
    public var container: String?
    public var isVideoDirect: Bool?
    public var isAudioDirect: Bool?
    public var bitrate: Int?
    public var framerate: Double?
    public var completionPercentage: Double?
    public var width: Int?
    public var height: Int?
    public var audioChannels: Int?
    public var hardwareAccelerationType: String?
    public var transcodeReasons: [String]?
}

public struct SessionInfo: Decodable, Sendable {
    public var id: String
    public var deviceId: String?
    public var transcodingInfo: TranscodingInfo?
}

/// A Live TV channel with what's on now.
public struct LiveChannel: Decodable, Sendable, Identifiable, Hashable {
    public var item: BaseItem
    public var currentProgram: BaseItem?
    public var id: String { item.id }

    enum Keys: String, CodingKey { case currentProgram }

    public init(item: BaseItem, currentProgram: BaseItem?) {
        self.item = item
        self.currentProgram = currentProgram
    }

    public init(from decoder: Decoder) throws {
        item = try BaseItem(from: decoder)
        currentProgram = try decoder.container(keyedBy: Keys.self).decodeIfPresent(BaseItem.self, forKey: .currentProgram)
    }

    public static func == (a: LiveChannel, b: LiveChannel) -> Bool { a.item == b.item && a.currentProgram?.id == b.currentProgram?.id }
    public func hash(into h: inout Hasher) { h.combine(item.id) }
}

/// A scheduled recording.
public struct LiveTimer: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String?
    public var programId: String?
    public var channelId: String?
    public var channelName: String?
    public var startDate: Date?
    public var endDate: Date?
    public var status: String?
    public var seriesTimerId: String?
    public var programInfo: BaseItem?
}

/// A SyncPlay group on the server.
public struct SyncPlayGroup: Decodable, Sendable, Identifiable, Hashable {
    public var groupId: String
    public var groupName: String?
    public var state: String?
    public var participants: [String]?
    public var id: String { groupId }
}

/// A "record the series" rule.
public struct LiveSeriesTimer: Decodable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String?
    public var channelName: String?
    public var recordNewOnly: Bool?
    public var recordAnyChannel: Bool?
    public var recordAnyTime: Bool?
}

/// Someone's session on the server (admin dashboard).
public struct AdminSession: Decodable, Sendable, Identifiable {
    public struct PlayState: Decodable, Sendable {
        public var positionTicks: Int64?
        public var isPaused: Bool?
        public var playMethod: String?
    }
    public var id: String
    public var userId: String?
    public var userName: String?
    public var client: String?
    public var deviceName: String?
    public var deviceId: String?
    public var applicationVersion: String?
    public var remoteEndPoint: String?
    public var lastActivityDate: Date?
    public var lastPlaybackCheckIn: Date?
    public var nowPlayingItem: BaseItem?
    public var playState: PlayState?
    public var transcodingInfo: TranscodingInfo?
    public var supportsRemoteControl: Bool?
}

public struct ServerTask: Decodable, Sendable, Identifiable {
    public struct LastResult: Decodable, Sendable {
        public var status: String?
        public var endTimeUtc: Date?
        public var errorMessage: String?
    }
    public var id: String
    public var name: String
    public var state: String?
    public var currentProgressPercentage: Double?
    public var category: String?
    public var description: String?
    public var key: String?
    public var lastExecutionResult: LastResult?
    public var isRunning: Bool { state == "Running" || state == "Cancelling" }
}

public struct ServerSystemInfo: Decodable, Sendable {
    public var serverName: String?
    public var version: String?
    public var operatingSystemDisplayName: String?
    public var hasUpdateAvailable: Bool?
    public var hasPendingRestart: Bool?
}

public struct ServerActivity: Decodable, Sendable, Identifiable {
    public var id: Int
    public var name: String?
    public var shortOverview: String?
    public var date: Date?
    public var severity: String?
    public var type: String?
}

// MARK: - Media info (quality and languages of the file)

public extension MediaStream {
    /// 4K, 1080p, 720p, 576p, 480p or SD. Width-led so letterboxed films
    /// (1920×800) still count as 1080p.
    var resolutionLabel: String? {
        guard type == .video else { return nil }
        let w = width ?? 0, h = height ?? 0
        guard w > 0 || h > 0 else { return nil }
        if w >= 3200 || h >= 1800 { return "4K" }
        if w >= 1800 || h >= 1000 { return "1080p" }
        if w >= 1200 || h >= 700 { return "720p" }
        if h >= 560 { return "576p" }
        if h >= 460 { return "480p" }
        return "SD"
    }

    /// "English", from ISO 639 codes such as "eng"; nil when unknown.
    var languageName: String? {
        guard let code = language?.lowercased(), !code.isEmpty, code != "und", code != "unk", code != "mis", code != "zxx" else { return nil }
        return Locale.current.localizedString(forLanguageCode: code) ?? code.uppercased()
    }

    var codecName: String? {
        guard let c = codec?.lowercased(), !c.isEmpty else { return nil }
        let names = ["hevc": "HEVC", "h265": "HEVC", "h264": "H.264", "avc": "H.264", "av1": "AV1", "vp9": "VP9",
                     "mpeg2video": "MPEG-2", "mpeg4": "MPEG-4", "vc1": "VC-1",
                     "truehd": "TrueHD", "eac3": "Dolby Digital Plus", "ac3": "Dolby Digital", "dts": "DTS",
                     "aac": "AAC", "flac": "FLAC", "opus": "Opus", "mp3": "MP3", "vorbis": "Vorbis",
                     "alac": "ALAC", "pcm_s16le": "PCM", "pcm_s24le": "PCM"]
        if c == "dts", let p = profile, p.localizedCaseInsensitiveContains("MA") { return "DTS-HD MA" }
        return names[c] ?? c.uppercased()
    }

    var channelName: String? {
        switch channels ?? 0 {
        case 0: return nil
        case 1: return "Mono"
        case 2: return "Stereo"
        case 6: return "5.1"
        case 8: return "7.1"
        case let n: return "\(n) ch"
        }
    }

    var isAtmos: Bool {
        ((profile ?? "") + " " + (displayTitle ?? "")).localizedCaseInsensitiveContains("atmos")
    }
}

public extension BaseItem {
    private var infoStreams: [MediaStream] { mediaSources?.first?.mediaStreams ?? mediaStreams ?? [] }

    /// Audio languages in file order, without repeats: "English, Japanese".
    var audioLanguages: [String] {
        var seen = Set<String>(), out: [String] = []
        for a in infoStreams where a.type == .audio {
            let name = a.languageName ?? "Unknown"
            if seen.insert(name).inserted { out.append(name) }
        }
        return out
    }

    /// Label–value rows describing the file: video quality, each audio
    /// track's language and format, subtitle languages, container and size.
    var mediaInfoRows: [(String, String)] {
        let streams = infoStreams
        var rows: [(String, String)] = []
        if let v = streams.first(where: { $0.type == .video }) {
            var parts = [v.resolutionLabel, v.codecName].compactMap { $0 }
            switch v.dynamicRange {
            case .dolbyVision: parts.append("Dolby Vision")
            case .hdr10Plus: parts.append("HDR10+")
            case .hdr10: parts.append("HDR10")
            case .hlg: parts.append("HLG")
            case .sdr: parts.append("SDR")
            }
            if let fps = v.realFrameRate, fps > 0 {
                parts.append(String(format: fps.rounded() == fps ? "%.0f fps" : "%.3g fps", fps))
            }
            if !parts.isEmpty { rows.append(("Video", parts.joined(separator: " · "))) }
        }
        let audio = streams.filter { $0.type == .audio }
        if !audio.isEmpty {
            let lines = audio.prefix(6).map { a -> String in
                let fmt = [a.codecName, a.isAtmos ? "Atmos" : nil, a.channelName].compactMap { $0 }.joined(separator: " ")
                let lang = a.languageName ?? "Unknown"
                return fmt.isEmpty ? lang : "\(lang) (\(fmt))"
            }
            rows.append(("Audio", lines.joined(separator: "\n") + (audio.count > 6 ? "\n+\(audio.count - 6) more" : "")))
        }
        var subSeen = Set<String>(), subs: [String] = []
        for t in streams where t.type == .subtitle {
            let name = t.languageName ?? "Unknown"
            if subSeen.insert(name).inserted { subs.append(name) }
        }
        if !subs.isEmpty {
            rows.append(("Subtitles", subs.prefix(8).joined(separator: ", ") + (subs.count > 8 ? " +\(subs.count - 8)" : "")))
        }
        if let src = mediaSources?.first {
            var parts: [String] = []
            if let c = src.container, !c.isEmpty { parts.append(c.split(separator: ",").first.map { $0.uppercased() } ?? c.uppercased()) }
            if let size = src.size { parts.append(size.byteString) }
            if let br = src.bitrate, br > 0 { parts.append(String(format: "%.1f Mbps", Double(br) / 1_000_000)) }
            if !parts.isEmpty { rows.append(("File", parts.joined(separator: " · "))) }
        }
        return rows
    }
}
