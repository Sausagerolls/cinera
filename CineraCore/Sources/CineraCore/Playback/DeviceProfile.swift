import Foundation
import AVFoundation
import VideoToolbox
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// MARK: - Capabilities

/// What this device can decode and display. Read once; cheap after that.
public struct DeviceCapabilities: Sendable {
    public let hevc: Bool
    public let av1: Bool
    /// Display + decoder can show HDR (HDR10, HLG, Dolby Vision).
    public let hdrDisplay: Bool
    public let dolbyVision: Bool
    public let maxHeadroom: Double

    @MainActor
    public static let current: DeviceCapabilities = {
        let hevc = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)
        #if os(macOS)
        // AV1 (like VP9) ships as a supplemental decoder on the Mac.
        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_AV1)
        #endif
        let av1 = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
        let eligible = AVPlayer.eligibleForHDRPlayback
        #if canImport(UIKit)
        let headroom = Double(UIScreen.main.potentialEDRHeadroom)
        #else
        let headroom = Double(NSScreen.screens.map(\.maximumPotentialExtendedDynamicRangeColorComponentValue).max() ?? 1)
        #endif
        // Every Apple device that is HDR-eligible decodes Dolby Vision
        // profiles 5 and 8.x (the ones Jellyfin can deliver to Apple players).
        return DeviceCapabilities(hevc: hevc, av1: av1, hdrDisplay: eligible,
                                  dolbyVision: eligible && hevc, maxHeadroom: headroom)
    }()

    public var summary: [(String, Bool)] {
        [("HEVC (H.265)", hevc), ("AV1", av1), ("HDR10 / HLG", hdrDisplay), ("Dolby Vision", dolbyVision)]
    }

    /// Rows for Settings: name, supported, and what happens when it isn't.
    public var details: [(name: String, ok: Bool, fallback: String)] {
        [("HEVC (H.265)", hevc, "Converted by your server"),
         ("AV1", av1, "No AV1 chip (M3 / A17 Pro and newer). mpv decodes it in software, otherwise your server converts it"),
         ("HDR10 / HLG", hdrDisplay, "Shown as SDR (tone-mapped)"),
         ("Dolby Vision", dolbyVision, "Shown as SDR (tone-mapped)")]
    }
}

// MARK: - Settings

public enum Bitrate: Int, CaseIterable, Identifiable, Sendable {
    case max = 200_000_000
    case mbps120 = 120_000_000
    case mbps80 = 80_000_000
    case mbps60 = 60_000_000
    case mbps40 = 40_000_000
    case mbps20 = 20_000_000
    case mbps15 = 15_000_000
    case mbps10 = 10_000_000
    case mbps8 = 8_000_000
    case mbps6 = 6_000_000
    case mbps4 = 4_000_000
    case mbps3 = 3_000_000
    case mbps2 = 2_000_000
    case mbps1_5 = 1_500_000
    case kbps720 = 720_000

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .max: return "Maximum (Original)"
        case .kbps720: return "720 kbps"
        default:
            let m = Double(rawValue) / 1_000_000
            let s = m.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(m)) : String(m)
            return "\(s) Mbps"
        }
    }

    /// Rough resolution these bitrates suit, shown as a hint.
    public var hint: String {
        switch rawValue {
        case 60_000_000...: return "4K"
        case 15_000_000..<60_000_000: return "1080p"
        case 6_000_000..<15_000_000: return "1080p · compressed"
        case 3_000_000..<6_000_000: return "720p"
        case 1_500_000..<3_000_000: return "480p"
        default: return "360p"
        }
    }

    /// Bytes per hour, for download size estimates.
    public var bytesPerHour: Int64 { Int64(rawValue) / 8 * 3600 }
}

public enum PreferredCodec: String, CaseIterable, Identifiable, Sendable {
    case hevc, h264
    public var id: String { rawValue }
    public var label: String { self == .hevc ? "HEVC (smaller files)" : "H.264 (most compatible)" }
}

public enum EngineMode: String, CaseIterable, Identifiable, Sendable {
    case automatic, native, mpv
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .automatic: return "Automatic"
        case .native: return "Apple Player"
        case .mpv: return "mpv"
        }
    }
    public var detail: String {
        switch self {
        case .automatic: return "Apple's player when it can play the file as-is (best for PiP, AirPlay and SharePlay); mpv for MKV, DTS, TrueHD and styled subtitles so the server doesn't have to convert them."
        case .native: return "Always use Apple's player. Files it can't play are converted by the server."
        case .mpv: return "Always use mpv. Plays nearly everything directly. No PiP, AirPlay or SharePlay."
        }
    }
}

public enum SkipMode: String, CaseIterable, Identifiable, Sendable {
    case button, automatic, off
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .button: return "Show Skip Button"
        case .automatic: return "Skip Automatically"
        case .off: return "Off"
        }
    }
}

/// User playback preferences (UserDefaults-backed).
@MainActor
@Observable
public final class PlaybackSettings {
    public static let shared = PlaybackSettings()

    private let d = UserDefaults.standard

    public var wifiBitrate: Bitrate { didSet { d.set(wifiBitrate.rawValue, forKey: "pb.wifiBitrate") } }
    public var cellularBitrate: Bitrate { didSet { d.set(cellularBitrate.rawValue, forKey: "pb.cellBitrate") } }
    public var preferredCodec: PreferredCodec { didSet { d.set(preferredCodec.rawValue, forKey: "pb.codec") } }
    /// Off = ask the server to tone-map HDR to SDR.
    public var allowHDR: Bool { didSet { d.set(allowHDR, forKey: "pb.hdr") } }
    public var forceTranscode: Bool { didSet { d.set(forceTranscode, forKey: "pb.forceTranscode") } }
    public var autoPlayNext: Bool { didSet { d.set(autoPlayNext, forKey: "pb.autoNext") } }
    public var skipIntros: SkipMode { didSet { d.set(skipIntros.rawValue, forKey: "pb.skipIntro") } }
    public var skipCredits: SkipMode { didSet { d.set(skipCredits.rawValue, forKey: "pb.skipCredits") } }
    public var preferredAudioLanguage: String { didSet { d.set(preferredAudioLanguage, forKey: "pb.audioLang") } }
    public var preferredSubtitleLanguage: String { didSet { d.set(preferredSubtitleLanguage, forKey: "pb.subLang") } }
    public var subtitlesOn: Bool { didSet { d.set(subtitlesOn, forKey: "pb.subsOn") } }
    public var subtitleScale: Double { didSet { d.set(subtitleScale, forKey: "pb.subScale") } }
    public var skipForwardSeconds: Int { didSet { d.set(skipForwardSeconds, forKey: "pb.skipFwd") } }
    public var skipBackSeconds: Int { didSet { d.set(skipBackSeconds, forKey: "pb.skipBack") } }
    public var engine: EngineMode { didSet { d.set(engine.rawValue, forKey: "pb.engine") } }

    private init() {
        wifiBitrate = .max; cellularBitrate = .mbps8; preferredCodec = .hevc; allowHDR = true
        forceTranscode = false; autoPlayNext = true; skipIntros = .button; skipCredits = .button
        preferredAudioLanguage = ""; preferredSubtitleLanguage = ""; subtitlesOn = false
        subtitleScale = 1; skipForwardSeconds = 30; skipBackSeconds = 10; engine = .automatic
        reload()
    }

    /// Re-reads every value (after an iCloud settings change).
    public func reload() {
        wifiBitrate = Bitrate(rawValue: d.integer(forKey: "pb.wifiBitrate")) ?? .max
        cellularBitrate = Bitrate(rawValue: d.integer(forKey: "pb.cellBitrate")) ?? .mbps8
        preferredCodec = PreferredCodec(rawValue: d.string(forKey: "pb.codec") ?? "") ?? .hevc
        allowHDR = d.object(forKey: "pb.hdr") as? Bool ?? true
        forceTranscode = d.bool(forKey: "pb.forceTranscode")
        autoPlayNext = d.object(forKey: "pb.autoNext") as? Bool ?? true
        skipIntros = SkipMode(rawValue: d.string(forKey: "pb.skipIntro") ?? "") ?? .button
        skipCredits = SkipMode(rawValue: d.string(forKey: "pb.skipCredits") ?? "") ?? .button
        preferredAudioLanguage = d.string(forKey: "pb.audioLang") ?? ""
        preferredSubtitleLanguage = d.string(forKey: "pb.subLang") ?? ""
        subtitlesOn = d.bool(forKey: "pb.subsOn")
        subtitleScale = d.object(forKey: "pb.subScale") as? Double ?? 1
        skipForwardSeconds = d.object(forKey: "pb.skipFwd") as? Int ?? 30
        skipBackSeconds = d.object(forKey: "pb.skipBack") as? Int ?? 10
        engine = EngineMode(rawValue: d.string(forKey: "pb.engine") ?? "") ?? .automatic
    }

    /// Bitrate for the current network.
    public var activeBitrate: Bitrate {
        Connectivity.shared.isExpensive || Connectivity.shared.isConstrained ? cellularBitrate : wifiBitrate
    }

    public var hdrEnabled: Bool { allowHDR && DeviceCapabilities.current.hdrDisplay }
}

// MARK: - Device profile

/// The Jellyfin DeviceProfile describing what AVPlayer can handle. The server
/// uses it to choose direct play, remux (direct stream) or transcode.
public struct DeviceProfile: Encodable, Sendable {
    public struct DirectPlay: Encodable, Sendable {
        var container: String
        var type = "Video"
        var videoCodec: String?
        var audioCodec: String?
    }
    public struct Transcoding: Encodable, Sendable {
        var container: String
        var type = "Video"
        var videoCodec: String
        var audioCodec: String
        var `protocol`: String
        var context = "Streaming"
        var maxAudioChannels = "8"
        var minSegments = 2
        var breakOnNonKeyFrames = true
        var copyTimestamps = false
        var enableSubtitlesInManifest = true
    }
    public struct Condition: Encodable, Sendable {
        var condition: String
        var property: String
        var value: String
        var isRequired = false
    }
    public struct Codec: Encodable, Sendable {
        var type = "Video"
        var codec: String
        var conditions: [Condition]
    }
    public struct Subtitle: Encodable, Sendable {
        var format: String
        var method: String
    }

    var name = "Cinera"
    var maxStreamingBitrate: Int
    var maxStaticBitrate: Int
    var musicStreamingTranscodingBitrate = 384_000
    var directPlayProfiles: [DirectPlay]
    var transcodingProfiles: [Transcoding]
    var codecProfiles: [Codec]
    var subtitleProfiles: [Subtitle]
    var containerProfiles: [String] = []
    var responseProfiles: [String] = []

    public enum Purpose: Sendable {
        case streaming
        case download
        /// mpv direct-plays any container/codec; the server only converts when
        /// the bitrate limit requires it.
        case mpv
        /// Downloads kept in their original container for mpv.
        case downloadAny
    }

    /// `maxWidth` caps the picture (e.g. 854 for 480p); `stereo` asks for
    /// two-channel AAC so a small download doesn't spend its bitrate on 5.1.
    @MainActor
    public static func make(bitrate: Int, purpose: Purpose = .streaming, maxWidth: Int? = nil, stereo: Bool = false) -> DeviceProfile {
        let caps = DeviceCapabilities.current
        let settings = PlaybackSettings.shared

        var videoCodecs = ["h264"]
        if caps.hevc { videoCodecs.insert("hevc", at: 0) }
        if caps.av1 { videoCodecs.append("av1") }
        let audio = "aac,ac3,eac3,alac,flac,mp3"

        let transcodeVideo = (settings.preferredCodec == .hevc && caps.hevc) ? "hevc,h264" : "h264"

        var directPlay = [
            DirectPlay(container: "mp4,m4v,mov", videoCodec: videoCodecs.joined(separator: ","), audioCodec: audio),
        ]
        if purpose == .mpv || purpose == .downloadAny {
            // Empty container/codec lists match everything.
            directPlay = [DirectPlay(container: "", videoCodec: nil, audioCodec: nil)]
        }

        // HLS with fMP4 segments: required for HEVC, keeps HDR metadata and
        // lets the server remux MKV without re-encoding video.
        let transcoding: [Transcoding]
        switch purpose {
        case .streaming, .mpv:
            transcoding = [Transcoding(container: "mp4", videoCodec: transcodeVideo + (caps.av1 ? ",av1" : ""),
                                       audioCodec: "aac,ac3,eac3,alac,flac", protocol: "hls")]
        case .download, .downloadAny:
            // Progressive MP4 file, playable offline by AVPlayer.
            transcoding = [Transcoding(container: "mp4", videoCodec: transcodeVideo,
                                       audioCodec: stereo ? "aac" : "aac,ac3,eac3",
                                       protocol: "http", maxAudioChannels: stereo ? "2" : "8", minSegments: 0,
                                       enableSubtitlesInManifest: false)]
        }

        let ranges: String
        if settings.hdrEnabled {
            var r = ["SDR", "HDR10", "HDR10Plus", "HLG"]
            if caps.dolbyVision { r += ["DOVI", "DOVIWithHDR10", "DOVIWithHLG", "DOVIWithSDR"] }
            ranges = r.joined(separator: "|")
        } else {
            ranges = "SDR"   // server tone-maps HDR to SDR
        }

        // Resolution cap: a wider source can't direct play, and the server
        // scales the conversion down to fit.
        let widthCap = maxWidth.map { [Condition(condition: "LessThanEqual", property: "Width", value: String($0), isRequired: true)] } ?? []
        var codecProfiles = [
            Codec(codec: "h264", conditions: [
                Condition(condition: "LessThanEqual", property: "VideoLevel", value: "52"),
                Condition(condition: "NotEquals", property: "IsInterlaced", value: "true"),
                Condition(condition: "EqualsAny", property: "VideoRangeType", value: "SDR"),
            ]),
            Codec(codec: "hevc", conditions: [
                Condition(condition: "EqualsAny", property: "VideoCodecTag", value: "hvc1|dvh1|hev1|dvhe"),
                Condition(condition: "EqualsAny", property: "VideoRangeType", value: ranges),
            ]),
            Codec(codec: "av1", conditions: [
                Condition(condition: "EqualsAny", property: "VideoRangeType", value: ranges),
            ]),
        ]
        if !widthCap.isEmpty {
            codecProfiles = codecProfiles.map { var c = $0; c.conditions += widthCap; return c }
        }
        if stereo {
            codecProfiles.append(Codec(type: "VideoAudio", codec: "", conditions: [
                Condition(condition: "LessThanEqual", property: "AudioChannels", value: "2", isRequired: true),
            ]))
        }

        let subs: [Subtitle]
        switch purpose {
        case .streaming:
            // Text subtitles are always fetched separately and drawn by
            // SubtitleOverlay (works the same for direct play, remux,
            // transcode and offline). Image subtitles are burned in.
            subs = [
                Subtitle(format: "vtt", method: "External"),
                Subtitle(format: "srt", method: "External"),
                Subtitle(format: "subrip", method: "External"),
                Subtitle(format: "mov_text", method: "External"),
                Subtitle(format: "ass", method: "External"),
                Subtitle(format: "ssa", method: "External"),
                Subtitle(format: "pgssub", method: "Encode"),
                Subtitle(format: "dvdsub", method: "Encode"),
                Subtitle(format: "dvbsub", method: "Encode"),
            ]
        case .mpv:
            // mpv renders embedded subtitles itself (styled ASS, PGS…); text
            // ones are also offered externally for the overlay.
            subs = ["ass", "ssa", "pgssub", "dvdsub", "dvbsub", "subrip", "srt", "vtt", "webvtt", "mov_text"]
                .map { Subtitle(format: $0, method: "Embed") }
                + ["vtt", "srt", "subrip", "ass", "ssa"].map { Subtitle(format: $0, method: "External") }
        case .download, .downloadAny:
            subs = [
                Subtitle(format: "vtt", method: "External"),
                Subtitle(format: "srt", method: "External"),
                Subtitle(format: "subrip", method: "External"),
            ]
        }

        return DeviceProfile(maxStreamingBitrate: bitrate, maxStaticBitrate: bitrate,
                             directPlayProfiles: directPlay, transcodingProfiles: transcoding,
                             codecProfiles: codecProfiles, subtitleProfiles: subs)
    }
}
