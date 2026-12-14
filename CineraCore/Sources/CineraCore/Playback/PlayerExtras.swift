import Foundation
import Observation
import SwiftUI

// MARK: - Subtitle style (Pro)

public enum SubtitleFont: String, CaseIterable, Identifiable, Sendable {
    case system, rounded, serif, mono
    public var id: String { rawValue }
    public var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    public var design: Font.Design {
        switch self {
        case .system: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .mono: return .monospaced
        }
    }
    /// Font family name for mpv.
    public var mpvFamily: String {
        switch self {
        case .system: return "Helvetica Neue"
        case .rounded: return "SF Pro Rounded"
        case .serif: return "New York"
        case .mono: return "Menlo"
        }
    }
}

public enum SubtitleColour: String, CaseIterable, Identifiable, Sendable {
    case white, yellow, cyan, green, pink
    public var id: String { rawValue }
    public var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    public var color: Color {
        switch self {
        case .white: return .white
        case .yellow: return Color(red: 1, green: 0.92, blue: 0.3)
        case .cyan: return Color(red: 0.45, green: 0.95, blue: 1)
        case .green: return Color(red: 0.55, green: 1, blue: 0.55)
        case .pink: return Color(red: 1, green: 0.6, blue: 0.85)
        }
    }
    /// "#RRGGBB" for mpv.
    public var hex: String {
        switch self {
        case .white: return "#FFFFFF"
        case .yellow: return "#FFEB4D"
        case .cyan: return "#73F2FF"
        case .green: return "#8CFF8C"
        case .pink: return "#FF99D9"
        }
    }
}

public enum SubtitleBackdrop: String, CaseIterable, Identifiable, Sendable {
    case shadow, outline, box
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .shadow: return "Drop Shadow"
        case .outline: return "Outline"
        case .box: return "Box"
        }
    }
}

// MARK: - Sleep timer

public enum SleepTimer: Equatable, Hashable, Sendable {
    case off
    case minutes(Int)
    case endOfItem

    public static let choices: [SleepTimer] = [.off, .minutes(15), .minutes(30), .minutes(45), .minutes(60), .minutes(90), .endOfItem]

    public var label: String {
        switch self {
        case .off: return "Off"
        case .minutes(let m): return "\(m) minutes"
        case .endOfItem: return "End of Episode or Film"
        }
    }
}

// MARK: - Preferences

/// Extra player preferences: subtitle styling, audio and picture tools
/// (Pro), and the true-black theme (Pro). Separate from PlaybackSettings so
/// the free basics stay simple.
@MainActor
@Observable
public final class PlayerPreferences {
    public static let shared = PlayerPreferences()
    private let d = UserDefaults.standard

    // Subtitle style (Pro)
    public var subtitleFont: SubtitleFont { didSet { d.set(subtitleFont.rawValue, forKey: "px.subFont") } }
    public var subtitleColour: SubtitleColour { didSet { d.set(subtitleColour.rawValue, forKey: "px.subColour") } }
    public var subtitleBackdrop: SubtitleBackdrop { didSet { d.set(subtitleBackdrop.rawValue, forKey: "px.subBackdrop") } }
    /// 0 = bottom edge, 1 = higher up the screen.
    public var subtitlePosition: Double { didSet { d.set(subtitlePosition, forKey: "px.subPosition") } }
    public var subtitleBold: Bool { didSet { d.set(subtitleBold, forKey: "px.subBold") } }

    // Audio tools (Pro)
    public var dialogueBoost: Bool { didSet { d.set(dialogueBoost, forKey: "px.dialogue") } }
    public var nightMode: Bool { didSet { d.set(nightMode, forKey: "px.night") } }

    // Picture tools (Pro)
    public var brightness: Double { didSet { d.set(brightness, forKey: "px.brightness") } }
    public var contrast: Double { didSet { d.set(contrast, forKey: "px.contrast") } }
    public var saturation: Double { didSet { d.set(saturation, forKey: "px.saturation") } }
    public var gamma: Double { didSet { d.set(gamma, forKey: "px.gamma") } }
    public var deband: Bool { didSet { d.set(deband, forKey: "px.deband") } }
    public var highQualityScaling: Bool { didSet { d.set(highQualityScaling, forKey: "px.hqscale") } }
    public var upscaler: AIUpscaler { didSet { d.set(upscaler.rawValue, forKey: "px.upscaler") } }
    public var detailBoost: DetailBoost { didSet { d.set(detailBoost.rawValue, forKey: "px.detailBoost") } }

    // Theme (Pro)
    public var trueBlack: Bool { didSet { d.set(trueBlack, forKey: "px.trueBlack") } }

    private init() {
        let d = UserDefaults.standard
        subtitleFont = SubtitleFont(rawValue: d.string(forKey: "px.subFont") ?? "") ?? .system
        subtitleColour = SubtitleColour(rawValue: d.string(forKey: "px.subColour") ?? "") ?? .white
        subtitleBackdrop = SubtitleBackdrop(rawValue: d.string(forKey: "px.subBackdrop") ?? "") ?? .shadow
        subtitlePosition = d.double(forKey: "px.subPosition")
        subtitleBold = d.object(forKey: "px.subBold") as? Bool ?? true
        dialogueBoost = d.bool(forKey: "px.dialogue")
        nightMode = d.bool(forKey: "px.night")
        brightness = d.double(forKey: "px.brightness")
        contrast = d.double(forKey: "px.contrast")
        saturation = d.double(forKey: "px.saturation")
        gamma = d.double(forKey: "px.gamma")
        deband = d.bool(forKey: "px.deband")
        highQualityScaling = d.bool(forKey: "px.hqscale")
        upscaler = AIUpscaler(rawValue: d.string(forKey: "px.upscaler") ?? "") ?? .off
        detailBoost = DetailBoost(rawValue: d.string(forKey: "px.detailBoost") ?? "") ?? .medium
        trueBlack = d.bool(forKey: "px.trueBlack")
    }

    private var pro: Bool { ProStore.shared.isPro }

    /// Picks up subtitle style and true black from another device (iCloud).
    public func reloadSynced() {
        let d = UserDefaults.standard
        if let f = SubtitleFont(rawValue: d.string(forKey: "px.subFont") ?? ""), f != subtitleFont { subtitleFont = f }
        if let c = SubtitleColour(rawValue: d.string(forKey: "px.subColour") ?? ""), c != subtitleColour { subtitleColour = c }
        if let b = SubtitleBackdrop(rawValue: d.string(forKey: "px.subBackdrop") ?? ""), b != subtitleBackdrop { subtitleBackdrop = b }
        if d.double(forKey: "px.subPosition") != subtitlePosition { subtitlePosition = d.double(forKey: "px.subPosition") }
        if let bold = d.object(forKey: "px.subBold") as? Bool, bold != subtitleBold { subtitleBold = bold }
        if d.bool(forKey: "px.trueBlack") != trueBlack { trueBlack = d.bool(forKey: "px.trueBlack") }
    }

    /// Style only applies with Pro; otherwise the default look.
    public var effectiveFont: SubtitleFont { pro ? subtitleFont : .system }
    public var effectiveColour: SubtitleColour { pro ? subtitleColour : .white }
    public var effectiveBackdrop: SubtitleBackdrop { pro ? subtitleBackdrop : .shadow }
    public var effectivePosition: Double { pro ? subtitlePosition : 0 }
    public var effectiveBold: Bool { pro ? subtitleBold : true }

    public var audioToolsOn: Bool { pro && (dialogueBoost || nightMode) }
    public var pictureToolsOn: Bool {
        pro && (brightness != 0 || contrast != 0 || saturation != 0 || gamma != 0 || deband || highQualityScaling || upscaler != .off)
    }
    /// Audio and picture tools are processed by mpv, so they switch playback to it.
    public var needsMPV: Bool { audioToolsOn || pictureToolsOn }
    public var isTrueBlack: Bool { pro && trueBlack && Theme.shared.appearance == .dark }

    public func resetPicture() {
        brightness = 0; contrast = 0; saturation = 0; gamma = 0; deband = false; highQualityScaling = false; upscaler = .off
    }

    /// mpv audio filter chain for the enabled tools, for a track with
    /// `channels` channels.
    ///
    /// Uses only filters in the bundled ffmpeg (pan, equalizer, volume:
    /// it has no compressor or limiter).
    ///
    /// Dialogue boost: surround tracks keep the centre channel (where
    /// dialogue lives) at full level while the others are lowered; every
    /// track gets a lift in the speech frequencies and less low rumble.
    /// Night mode: deep bass (explosions, scores) turned well down and
    /// voices lifted, so the volume can stay low. Each tool is a separate
    /// filter, so one failing can't stop the other.
    func mpvAudioFilter(channels: Int?) -> String {
        guard pro else { return "" }
        var f: [String] = []
        if dialogueBoost {
            switch channels ?? 2 {
            case 8...:
                f.append("lavfi=[pan=stereo|c0=0.45*c0+0.9*c2+0.2*c4+0.2*c6|c1=0.45*c1+0.9*c2+0.2*c5+0.2*c7]")
            case 6, 7:
                f.append("lavfi=[pan=stereo|c0=0.5*c0+0.9*c2+0.25*c4|c1=0.5*c1+0.9*c2+0.25*c5]")
            default:
                break
            }
            f.append("lavfi=[equalizer=f=2800:t=q:w=1.4:g=6,equalizer=f=1200:t=q:w=1:g=3,equalizer=f=120:t=q:w=1:g=-4]")
        }
        if nightMode {
            f.append("lavfi=[equalizer=f=50:t=q:w=1.2:g=-12,equalizer=f=110:t=q:w=1:g=-8,equalizer=f=3000:t=q:w=1.5:g=3]")
        }
        return f.joined(separator: ",")
    }
}

// MARK: - Per-show presets (Pro)

public struct ShowPreset: Codable, Sendable, Equatable {
    /// ISO 639-2 language, nil = app default.
    public var audioLanguage: String?
    /// ISO 639-2 language, "off" for no subtitles, nil = app default.
    public var subtitleLanguage: String?
    public var skipIntros: String?   // SkipMode raw value
    public var bitrate: Int?         // Bitrate raw value

    public init() {}
    public var isEmpty: Bool { audioLanguage == nil && subtitleLanguage == nil && skipIntros == nil && bitrate == nil }
}

/// Remembers playback choices for each show.
@MainActor
@Observable
public final class ShowPresets {
    public static let shared = ShowPresets()
    public private(set) var presets: [String: ShowPreset]
    private let key = "cinera.showPresets"

    private init() {
        presets = (UserDefaults.standard.data(forKey: key)).flatMap { try? JSONDecoder().decode([String: ShowPreset].self, from: $0) } ?? [:]
    }

    public func preset(for seriesId: String?) -> ShowPreset? {
        guard ProStore.shared.isPro, let seriesId, let p = presets[seriesId], !p.isEmpty else { return nil }
        return p
    }

    public func set(_ p: ShowPreset, for seriesId: String) {
        presets[seriesId] = p.isEmpty ? nil : p
        if let data = try? JSONEncoder().encode(presets) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// Neural-network upscaling, run by mpv on the GPU as it draws each frame.
/// Only kicks in when the video is shown noticeably larger than its own
/// size (e.g. 720p or 1080p on a bigger or sharper screen).
public enum AIUpscaler: String, CaseIterable, Identifiable, Sendable {
    case off, auto, liveAction, animation

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .off: return "Off"
        case .auto: return "Automatic"
        case .liveAction: return "Live Action"
        case .animation: return "Animation"
        }
    }
    public var detail: String {
        switch self {
        case .off: return "Standard scaling."
        case .auto: return "Picks Animation for animated titles and Live Action for everything else."
        case .liveAction: return "FSRCNNX: sharper detail and cleaner edges for film and TV."
        case .animation: return "Anime4K: crisp lines and flat colour for cartoons and anime."
        }
    }

    /// The model actually used for an item (resolves Automatic).
    public func resolved(for item: BaseItem?) -> AIUpscaler {
        guard self == .auto else { return self }
        let genres = item?.genres ?? []
        let animated = genres.contains { g in ["animation", "anime", "animated", "cartoon"].contains { g.lowercased().contains($0) } }
        return animated ? .animation : .liveAction
    }

    /// Shader files for mpv's glsl-shaders, empty when off.
    public var shaderPaths: [String] {
        let name: String
        switch self {
        case .off, .auto: return []
        case .liveAction: name = "FSRCNNX_x2_8-0-4-1"
        case .animation: name = "Anime4K_Upscale_CNN_x2_M"
        }
        guard let url = Bundle.module.url(forResource: name, withExtension: "glsl", subdirectory: "Shaders") else { return [] }
        return [url.path]
    }
}

/// Contrast-adaptive sharpening (AMD FidelityFX CAS) run after the AI
/// model, so the result is visibly crisper even on soft or compressed
/// sources, and when the video already fills the screen.
public enum DetailBoost: String, CaseIterable, Identifiable, Sendable {
    case off, low, medium, high

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .off: return "Off"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }
    /// CAS "Sharpness" (0…1).
    var sharpness: Double? {
        switch self {
        case .off: return nil
        case .low: return 0.2
        case .medium: return 0.55
        case .high: return 1.0
        }
    }
    static var shaderPath: String? {
        Bundle.module.url(forResource: "CAS", withExtension: "glsl", subdirectory: "Shaders")?.path
    }

    /// mpv glsl-shaders and glsl-shader-opts for an upscaler with this boost.
    public static func mpvChain(_ upscaler: AIUpscaler, boost: DetailBoost) -> (shaders: String, opts: String) {
        guard upscaler != .off, upscaler != .auto else { return ("", "") }
        var paths = upscaler.shaderPaths
        var opts = ""
        if let s = boost.sharpness, let cas = shaderPath {
            paths.append(cas)
            opts = String(format: "Sharpness=%.2f", s)
        }
        return (paths.joined(separator: ":"), opts)
    }
}
