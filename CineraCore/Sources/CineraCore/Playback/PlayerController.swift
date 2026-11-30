import Foundation
import AVFoundation
import Observation
import CoreGraphics
import ImageIO
#if canImport(UIKit)
import UIKit
#endif

public enum PlayMethod: String, Sendable {
    case directPlay = "DirectPlay"
    case directStream = "DirectStream"
    case transcode = "Transcode"
    case offline = "Offline"
    case fromMac = "FromMac"

    public var label: String {
        switch self {
        case .directPlay: return "Direct Play"
        case .directStream: return "Direct Stream (remux)"
        case .transcode: return "Transcoding"
        case .offline: return "Downloaded"
        case .fromMac: return "From Your Mac"
        }
    }
}

/// Drives one video playback session: resolves the stream with the server,
/// owns the AVPlayer, reports progress, handles track switching, segment
/// skipping, trickplay and up-next. Platform views only render its state.
@MainActor
@Observable
public final class PlayerController {
    public private(set) var item: BaseItem
    public let player = AVPlayer()

    public private(set) var isPlaying = false {
        didSet { if isPlaying != oldValue { keepDisplayAwake(isPlaying) } }
    }
    /// Mac: stops the display dimming and sleeping while a video plays
    /// (iOS does this with the idle timer in the player screen).
    @ObservationIgnored private var awakeActivity: NSObjectProtocol?
    private func keepDisplayAwake(_ on: Bool) {
        #if os(macOS)
        if on, awakeActivity == nil {
            awakeActivity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated],
                                                                 reason: "Playing video")
        } else if !on, let a = awakeActivity {
            ProcessInfo.processInfo.endActivity(a)
            awakeActivity = nil
        }
        #endif
    }
    public private(set) var isBuffering = true
    public private(set) var currentTime: TimeInterval = 0
    public private(set) var duration: TimeInterval = 0
    public private(set) var bufferedTime: TimeInterval = 0
    public private(set) var playMethod: PlayMethod?
    public private(set) var errorMessage: String?
    public private(set) var mediaSource: MediaSource?
    public private(set) var streamBitrate: Bitrate
    public private(set) var isHDRContent = false
    /// Set while mpv (rather than AVPlayer) is rendering.
    public private(set) var mpv: MPVEngine?
    public var usesMPV: Bool { mpv != nil }
    @ObservationIgnored private var mpvVolume: Float = 1
    @ObservationIgnored private var mpvMuted = false

    public private(set) var audioTracks: [MediaStream] = []
    public private(set) var selectedAudioIndex: Int?
    public private(set) var subtitleOptions: [SubtitleOption] = []
    public private(set) var selectedSubtitleIndex: Int?
    public private(set) var subtitleText: String?

    public private(set) var segments: [MediaSegment] = []
    public private(set) var activeSegment: MediaSegment?
    public private(set) var nextEpisode: BaseItem?
    /// Seconds left before up-next auto-plays; nil when the card is hidden.
    public private(set) var upNextCountdown: Int?
    public private(set) var trickplay: TrickplayProvider?
    public var isScrubbing = false

    /// Positive = subtitles later. Applies to the overlay and to mpv.
    public var subtitleDelay: Double = 0 {
        didSet {
            mpv?.setSubtitleDelay(subtitleDelay)
            subtitleText = subtitleDoc?.text(at: currentTime - subtitleDelay)
        }
    }
    /// Positive = audio later (mpv only).
    public var audioDelay: Double = 0 { didSet { mpv?.setAudioDelay(audioDelay) } }

    public var sleepTimer: SleepTimer = .off {
        didSet {
            if case .minutes(let m) = sleepTimer { sleepDeadline = Date().addingTimeInterval(Double(m) * 60) }
            else { sleepDeadline = nil }
        }
    }
    @ObservationIgnored private var sleepDeadline: Date?
    public var sleepRemaining: TimeInterval? { sleepDeadline.map { max($0.timeIntervalSinceNow, 0) } }

    @ObservationIgnored private var preset: ShowPreset?

    /// Set when playback should be dismissed (end of content, no next episode).
    public private(set) var didFinish = false

    @ObservationIgnored private var playSessionId: String?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var itemObservations: [NSKeyValueObservation] = []
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var lastReport = Date.distantPast
    @ObservationIgnored private var subtitleDoc: SubtitleDocument?
    @ObservationIgnored private var skippedSegments: Set<String> = []
    @ObservationIgnored private var dismissedUpNext = false
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var hasReportedStart = false

    private var client: JellyfinClient? { Session.shared.client }
    private var settings: PlaybackSettings { PlaybackSettings.shared }

    public init(item: BaseItem) {
        self.item = item
        self.streamBitrate = PlaybackSettings.shared.activeBitrate
        configureAudioSession()
        NowPlaying.attach(self)
        player.allowsExternalPlayback = true
        player.appliesMediaSelectionCriteriaAutomatically = false
        addObservers()
    }

    // MARK: - Lifecycle

    /// Starts playback. `startAt` nil = resume from the saved position.
    public func start(at startAt: TimeInterval? = nil) async {
        errorMessage = nil
        didFinish = false
        applyPreset()
        let resume = startAt ?? (item.progress != nil ? item.resumePosition : 0)
        await load(startAt: resume, audioIndex: nil, subtitleIndex: nil)
        await loadExtras()
    }

    private func applyPreset() {
        preset = ShowPresets.shared.preset(for: item.seriesId)
        if let br = preset?.bitrate, let b = Bitrate(rawValue: br) { streamBitrate = b }
    }

    private var preferredAudioLanguage: String? {
        let l = preset?.audioLanguage ?? settings.preferredAudioLanguage
        return l.isEmpty ? nil : l
    }

    /// Stops playback and tells the server.
    public func stop() async {
        keepDisplayAwake(false)
        countdownTask?.cancel()
        NowPlaying.clear()
        player.pause()
        await reportStopped()
        if let sid = playSessionId, playMethod == .transcode || playMethod == .directStream {
            await client?.stopTranscode(playSessionId: sid)
        }
        player.replaceCurrentItem(with: nil)
        mpv?.destroy()
        mpv = nil
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        observations.removeAll()
        itemObservations.removeAll()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
    }

    private func load(startAt: TimeInterval, audioIndex: Int?, subtitleIndex: Int?, keepSubtitle: SubtitleOption? = nil) async {
        isBuffering = true
        // A new title: no Up Next card from the previous one.
        countdownTask?.cancel()
        upNextCountdown = nil

        // 1. Downloaded copy wins.
        if let local = DownloadManager.shared.localFile(for: item.id) {
            playMethod = .offline
            mediaSource = DownloadManager.shared.record(for: item.id)?.item.mediaSources?.first
            audioTracks = []
            subtitleOptions = DownloadManager.shared.localSubtitles(for: item.id)
            let nativeFile = ["mp4", "m4v", "mov"].contains(local.pathExtension.lowercased())
            replaceItem(url: local, startAt: startAt,
                        useMPV: !nativeFile || settings.engine == .mpv || PlayerPreferences.shared.needsMPV)
            if !usesMPV { loadLocalAudioTracks() } else {
                audioTracks = mediaSource?.audioStreams ?? []
                selectedAudioIndex = mediaSource?.defaultAudioStreamIndex ?? audioTracks.first?.index
                // Downloads with several languages: play the preferred one.
                if audioIndex == nil, let lang = preferredAudioLanguage,
                   let match = audioTracks.first(where: { Languages.same($0.language, lang) }) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.selectAudio(match.index) }
                }
            }
            applyDefaultSubtitle(preferred: keepSubtitle)
            return
        }

        // 2. Shared from the Mac, when the server isn't available.
        #if os(iOS)
        if Connectivity.shared.isOffline || client == nil, let remote = ShareClient.shared.streamURL(for: item.id) {
            playMethod = .fromMac
            let title = ShareClient.shared.titles[item.id]
            mediaSource = title?.item.mediaSources?.first
            audioTracks = mediaSource?.audioStreams ?? []
            subtitleOptions = ShareClient.shared.subtitles(for: item.id)
            let ext = (title?.fileExtension ?? "mp4").lowercased()
            replaceItem(url: remote, startAt: startAt,
                        useMPV: !["mp4", "m4v", "mov"].contains(ext) || settings.engine == .mpv || PlayerPreferences.shared.needsMPV)
            if !usesMPV { loadLocalAudioTracks() }
            applyDefaultSubtitle(preferred: keepSubtitle)
            return
        }
        #endif

        guard let client, !Connectivity.shared.offlineMode else {
            errorMessage = Connectivity.shared.offlineMode
                ? "Offline Mode is on and this title isn't downloaded."
                : "This title isn't downloaded and the server can't be reached."
            isBuffering = false
            return
        }

        // 2. Ask the server how to play it.
        let wantMPV = (settings.engine == .mpv || PlayerPreferences.shared.needsMPV) && !settings.forceTranscode
        let profile = DeviceProfile.make(bitrate: streamBitrate.rawValue, purpose: wantMPV ? .mpv : .streaming)
        var req = JellyfinClient.PlaybackInfoRequest(deviceProfile: profile)
        req.maxStreamingBitrate = streamBitrate.rawValue
        req.startTimeTicks = startAt.ticks
        req.audioStreamIndex = audioIndex
        req.subtitleStreamIndex = subtitleIndex
        req.mediaSourceId = mediaSource?.id
        if settings.forceTranscode {
            req.enableDirectPlay = false
            req.enableDirectStream = false
            req.allowVideoStreamCopy = false
        }

        do {
            var info = try await client.playbackInfo(item.id, req)
            var useMPV = wantMPV
            // Automatic: if Apple's player would need the server to remux or
            // convert, and the file fits the bitrate limit, let mpv play it as-is.
            if settings.engine == .automatic, !settings.forceTranscode, let first = info.mediaSources.first,
               first.supportsDirectPlay != true, (first.bitrate ?? 0) <= streamBitrate.rawValue {
                var mreq = req
                mreq.deviceProfile = DeviceProfile.make(bitrate: streamBitrate.rawValue, purpose: .mpv)
                if let alt = try? await client.playbackInfo(item.id, mreq), alt.mediaSources.first?.supportsDirectPlay == true {
                    if let sid = info.playSessionId { await client.stopTranscode(playSessionId: sid) }
                    info = alt
                    useMPV = true
                }
            }
            DebugLog.write("[Player] \(item.id) direct=\(info.mediaSources.first?.supportsDirectPlay ?? false) mpv=\(useMPV) bitrate=\(streamBitrate.rawValue)")
            if let code = info.errorCode { throw JellyfinError.message(Self.describe(code)) }
            guard let source = info.mediaSources.first else { throw JellyfinError.message("No playable media found.") }
            playSessionId = info.playSessionId
            mediaSource = source
            isHDRContent = source.videoStream?.dynamicRange != .sdr && source.videoStream?.dynamicRange != nil

            let url: URL?
            // Jellyfin's HLS playlists always span the whole title (segments
            // are transcoded on demand), so stream time == title time and we
            // simply seek to the start position.
            let offset: TimeInterval = startAt
            if source.supportsDirectPlay == true && !settings.forceTranscode {
                playMethod = .directPlay
                url = client.directPlayURL(itemId: item.id, source: source, playSessionId: info.playSessionId)
            } else if let t = source.transcodingUrl {
                playMethod = source.supportsDirectStream == true && !settings.forceTranscode ? .directStream : .transcode
                url = client.absolute(t)
            } else {
                throw JellyfinError.message("The server can't stream this file to this device.")
            }
            guard let url else { throw JellyfinError.invalidURL }

            audioTracks = source.audioStreams
            selectedAudioIndex = audioIndex ?? source.defaultAudioStreamIndex ?? audioTracks.first?.index
            // Audio description (Accessibility), in the preferred language if possible.
            var adPicked = false
            if audioIndex == nil, DisplayPreferences.shared.preferAudioDescription {
                func isAD(_ s: MediaStream) -> Bool {
                    let t = (s.displayTitle ?? s.title ?? "").lowercased()
                    return t.contains("description") || t.contains("descriptive") || t.contains(" ad") || t.hasPrefix("ad ")
                }
                let ad = audioTracks.first { isAD($0) && (preferredAudioLanguage == nil || Languages.same($0.language, preferredAudioLanguage)) }
                    ?? audioTracks.first(where: isAD)
                if let ad, ad.index != selectedAudioIndex {
                    if let sid = info.playSessionId, playMethod != .directPlay { await client.stopTranscode(playSessionId: sid) }
                    if !(useMPV && playMethod == .directPlay) {
                        await load(startAt: startAt, audioIndex: ad.index, subtitleIndex: subtitleIndex, keepSubtitle: keepSubtitle)
                        return
                    }
                    selectedAudioIndex = ad.index
                    adPicked = true
                }
            }
            // Preferred audio language (app setting or this show's preset).
            if audioIndex == nil, !adPicked, let lang = preferredAudioLanguage,
               let match = audioTracks.first(where: { Languages.same($0.language, lang) }), match.index != selectedAudioIndex {
                if useMPV && playMethod == .directPlay {
                    selectedAudioIndex = match.index   // applied to mpv after load
                } else {
                    if let sid = info.playSessionId, playMethod != .directPlay { await client.stopTranscode(playSessionId: sid) }
                    await load(startAt: startAt, audioIndex: match.index, subtitleIndex: subtitleIndex, keepSubtitle: keepSubtitle)
                    return
                }
            }
            subtitleOptions = source.subtitleStreams.map { s in
                let isText = s.isTextSubtitleStream ?? true
                var subURL: URL?
                if isText {
                    if let d = s.deliveryUrl { subURL = client.absolute(d) }
                    else { subURL = client.subtitleURL(itemId: item.id, sourceId: source.id, index: s.index) }
                }
                return SubtitleOption(streamIndex: s.index, label: s.label, language: s.language,
                                      isForced: s.isForced ?? false, isText: isText, url: subURL)
            }

            replaceItem(url: url, startAt: offset, useMPV: useMPV && playMethod == .directPlay)
            if let subtitleIndex, subtitleOptions.first(where: { $0.streamIndex == subtitleIndex })?.isText == false {
                selectedSubtitleIndex = subtitleIndex   // burned in
                subtitleDoc = nil
                subtitleText = nil
            } else {
                applyDefaultSubtitle(preferred: keepSubtitle)
            }
        } catch {
            errorMessage = error.localizedDescription
            DebugLog.write("[Player] error \(item.id): \(error.localizedDescription)")
            isBuffering = false
        }
    }

    /// For HLS transcodes started mid-way, the stream's 0 is `timeOffset` in
    /// the title. Everything user-facing works in title time.
    @ObservationIgnored private var timeOffset: TimeInterval = 0

    private func replaceItem(url: URL, startAt: TimeInterval, timeOffset: TimeInterval = 0, useMPV: Bool = false) {
        self.timeOffset = timeOffset
        if useMPV {
            player.replaceCurrentItem(with: nil)
            if mpv == nil {
                let engine = MPVEngine(hdr: settings.hdrEnabled)
                guard engine.isReady else {
                    errorMessage = "The mpv player couldn't start on this device."
                    return
                }
                engine.onEvent = { [weak self] e in self?.handleMPV(e) }
                engine.setVolume(mpvVolume)
                engine.setMuted(mpvMuted)
                engine.setRate(rate)
                mpv = engine
            }
            duration = item.runtime ?? 0
            mpv?.load(url, start: startAt)
            mpv?.selectSubtitle(nil)
            applyMPVOptions()
            mpv?.play()
            hasReportedStart = false
            return
        }
        if mpv != nil { mpv?.destroy(); mpv = nil }
        let asset = AVURLAsset(url: url)
        let playerItem = AVPlayerItem(asset: asset)
        playerItem.preferredForwardBufferDuration = 20
        if streamBitrate != .max { playerItem.preferredPeakBitRate = Double(streamBitrate.rawValue) }
        player.replaceCurrentItem(with: playerItem)
        observeItem(playerItem)
        if startAt > 1 {
            player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        duration = item.runtime ?? 0
        SharePlayManager.shared.coordinate(player, itemId: item.id)
        player.play()
        hasReportedStart = false
    }

    private static func describe(_ code: String) -> String {
        switch code {
        case "NotAllowed": return "Your account isn't allowed to play this."
        case "NoCompatibleStream": return "No compatible stream. Try enabling transcoding on the server."
        case "RateLimitExceeded": return "Bitrate limit exceeded for your account."
        default: return "Playback error (\(code))."
        }
    }

    /// Items to play in order (a playlist). "Next" follows this list
    /// instead of the show's episode order when the current item is in it.
    public var queue: [BaseItem] = []

    /// What plays after this: the rest of the playlist, or the next
    /// episodes of the show.
    public private(set) var upcoming: [BaseItem] = []

    /// Jumps to an item from `upcoming`.
    public func jump(to next: BaseItem) {
        nextEpisode = next
        playNext()
    }

    private var queuedNext: BaseItem? {
        guard let i = queue.firstIndex(where: { $0.id == item.id }), i + 1 < queue.count else { return nil }
        return queue[i + 1]
    }

    private func loadExtras() async {
        if let q = queuedNext { nextEpisode = q }
        guard let client, !Connectivity.shared.isOffline else {
            if nextEpisode == nil { nextEpisode = OfflineCatalog.nextEpisode(after: item) }
            // Downloads keep their intro/credits timings for skip buttons.
            segments = DownloadManager.shared.record(for: item.id)?.segments ?? []
            if segments.isEmpty, let rec = DownloadManager.shared.record(for: item.id) {
                segments = (rec.item.chapters ?? item.chapters ?? []).segments(itemId: item.id, runtime: item.runtime)
            }
            DebugLog.write("[Segments] offline \(item.id): \(segments.count) saved")
            upcoming = OfflineCatalog.episodes(after: item, limit: 12)
            if let i = queue.firstIndex(where: { $0.id == item.id }) { upcoming = Array(queue.dropFirst(i + 1).prefix(20)) }
            return
        }
        if let full = try? await client.item(item.id) {
            let pos = item.userData
            item = full
            if item.userData == nil { item.userData = pos }
        }
        if let src = mediaSource?.id ?? item.mediaSources?.first?.id {
            trickplay = TrickplayProvider(item: item, sourceId: src, client: client)
        }
        segments = (try? await client.mediaSegments(item.id)) ?? []
        if segments.isEmpty, let saved = DownloadManager.shared.record(for: item.id)?.segments, !saved.isEmpty { segments = saved }
        if segments.isEmpty { segments = (item.chapters ?? []).segments(itemId: item.id, runtime: item.runtime) }
        if !segments.isEmpty { DownloadManager.shared.noteSegments(item.id, segments) }
        DebugLog.write("[Segments] using \(segments.count) for \(item.id) (chapters: \((item.chapters ?? []).compactMap(\.name).prefix(12).joined(separator: ", ")))")
        if queuedNext == nil, item.isEpisode, let sid = item.seriesId {
            nextEpisode = try? await client.episode(after: item.id, seriesId: sid)
        }
        if let i = queue.firstIndex(where: { $0.id == item.id }) {
            upcoming = Array(queue.dropFirst(i + 1).prefix(20))
        } else if item.isEpisode, let sid = item.seriesId {
            upcoming = (try? await client.episodes(after: item.id, seriesId: sid, limit: 12)) ?? []
        } else {
            upcoming = []
        }
    }

    // MARK: - Transport

    public func togglePlay() { isPlaying ? pause() : play() }

    public func play() {
        if didFinish { didFinish = false; seek(to: 0) }
        if let mpv { mpv.play() } else { player.play() }
    }

    public func pause() {
        if let mpv { mpv.pause() } else { player.pause() }
        Task { await reportProgress(force: true) }
    }

    public func seek(to time: TimeInterval) {
        let t = min(max(time, 0), max(duration - 1, 0))
        currentTime = t
        subtitleText = subtitleDoc?.text(at: t - subtitleDelay)
        let streamTime = t - timeOffset
        if streamTime < 0 {
            // Before the start of a mid-way transcode: re-request from there.
            Task { await load(startAt: t, audioIndex: selectedAudioIndex, subtitleIndex: burnedInSubtitle, keepSubtitle: currentTextSubtitle) }
            return
        }
        if let mpv { mpv.seek(to: streamTime) }
        else { player.seek(to: CMTime(seconds: streamTime, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
        if t < duration - 40 { dismissedUpNext = false; upNextCountdown = nil; countdownTask?.cancel() }
    }

    public func skip(by seconds: TimeInterval) { seek(to: currentTime + seconds) }
    public func skipForward() { skip(by: Double(settings.skipForwardSeconds)) }
    public func skipBackward() { skip(by: -Double(settings.skipBackSeconds)) }

    public var volume: Float {
        get { mpv != nil ? mpvVolume : player.volume }
        set {
            let v = min(max(newValue, 0), 1)
            mpvVolume = v
            player.volume = v
            mpv?.setVolume(v)
        }
    }

    public var isMuted: Bool {
        get { mpv != nil ? mpvMuted : player.isMuted }
        set { mpvMuted = newValue; player.isMuted = newValue; mpv?.setMuted(newValue) }
    }

    public var rate: Float = 1 {
        didSet {
            mpv?.setRate(rate)
            player.defaultRate = rate
            if isPlaying && mpv == nil { player.rate = rate }
        }
    }

    // MARK: - mpv

    private func handleMPV(_ e: MPVEngine.Event) {
        switch e {
        case .time(let t): tick(seconds: t)
        case .duration(let d): if d > 0 { duration = max(d + timeOffset, item.runtime ?? 0) }
        case .paused(let p):
            isPlaying = !p
            if !p { isBuffering = false }
            Task { await reportProgress(force: true) }
        case .buffering(let b): isBuffering = b
        case .loaded: isBuffering = false
        case .ended: if !didFinish { handleEnd() }
        case .failed(let m): errorMessage = "mpv couldn't play this file (\(m))."; isBuffering = false
        }
    }

    /// Tools, subtitle style, delays and track choice for mpv.
    private func applyMPVOptions() {
        guard let mpv else { return }
        let px = PlayerPreferences.shared
        let pro = ProStore.shared.isPro
        mpv.setProperty("af", px.mpvAudioFilter)
        mpv.setProperty("brightness", String(Int(pro ? px.brightness : 0)))
        mpv.setProperty("contrast", String(Int(pro ? px.contrast : 0)))
        mpv.setProperty("saturation", String(Int(pro ? px.saturation : 0)))
        mpv.setProperty("gamma", String(Int(pro ? px.gamma : 0)))
        mpv.setProperty("deband", pro && px.deband ? "yes" : "no")
        mpv.setProperty("scale", pro && px.highQualityScaling ? "ewa_lanczossharp" : "spline36")
        // Plain-text subtitle look (ASS keeps its own styling).
        mpv.setProperty("sub-font", px.effectiveFont.mpvFamily)
        mpv.setProperty("sub-color", px.effectiveColour.hex)
        mpv.setProperty("sub-bold", px.effectiveBold ? "yes" : "no")
        mpv.setProperty("sub-scale", String(settings.subtitleScale))
        mpv.setProperty("sub-pos", String(Int(100 - px.effectivePosition * 40)))
        switch px.effectiveBackdrop {
        case .shadow: mpv.setProperty("sub-border-size", "0"); mpv.setProperty("sub-shadow-offset", "2"); mpv.setProperty("sub-back-color", "#00000000")
        case .outline: mpv.setProperty("sub-border-size", "3"); mpv.setProperty("sub-shadow-offset", "0"); mpv.setProperty("sub-back-color", "#00000000")
        case .box: mpv.setProperty("sub-border-style", "background-box"); mpv.setProperty("sub-back-color", "#99000000")
        }
        mpv.setSubtitleDelay(subtitleDelay)
        mpv.setAudioDelay(audioDelay)
        if let a = selectedAudioIndex, let id = mpvTrackId(for: a, type: .audio) { mpv.selectAudio(id) }
    }

    /// Re-applies tools after the user changes them mid-playback.
    public func refreshTools() {
        if PlayerPreferences.shared.needsMPV && mpv == nil && playMethod != nil {
            let t = currentTime
            Task { await load(startAt: t, audioIndex: selectedAudioIndex, subtitleIndex: burnedInSubtitle, keepSubtitle: currentTextSubtitle) }
        } else {
            applyMPVOptions()
        }
    }

    /// mpv numbers tracks from 1 within each type, in container order.
    private func mpvTrackId(for index: Int, type: MediaStreamType) -> Int? {
        let embedded = (mediaSource?.mediaStreams ?? []).filter { $0.type == type && !($0.isExternal ?? false) }
        return embedded.firstIndex { $0.index == index }.map { $0 + 1 }
    }

    // MARK: - Tracks

    private var burnedInSubtitle: Int? {
        guard let i = selectedSubtitleIndex, subtitleOptions.first(where: { $0.streamIndex == i })?.isText == false else { return nil }
        return i
    }
    private var currentTextSubtitle: SubtitleOption? {
        guard let i = selectedSubtitleIndex else { return nil }
        return subtitleOptions.first { $0.streamIndex == i && $0.isText }
    }

    public func selectAudio(_ index: Int) {
        guard index != selectedAudioIndex else { return }
        if let mpv, let id = mpvTrackId(for: index, type: .audio) {
            mpv.selectAudio(id)
            selectedAudioIndex = index
            return
        }
        if playMethod == .offline || playMethod == .fromMac {
            selectLocalAudio(index)
            return
        }
        let t = currentTime
        Task { await load(startAt: t, audioIndex: index, subtitleIndex: burnedInSubtitle, keepSubtitle: currentTextSubtitle) }
    }

    public func selectSubtitle(_ index: Int?) {
        let wasBurned = burnedInSubtitle != nil && mpv == nil
        settings.subtitlesOn = index != nil
        mpv?.selectSubtitle(nil)
        if let mpv, let index, let option = subtitleOptions.first(where: { $0.streamIndex == index }), !option.isText,
           let id = mpvTrackId(for: index, type: .subtitle) {
            // mpv draws image subtitles itself: no burn-in, no restart.
            subtitleDoc = nil
            subtitleText = nil
            selectedSubtitleIndex = index
            mpv.selectSubtitle(id)
            return
        }
        guard let index, let option = subtitleOptions.first(where: { $0.streamIndex == index }) else {
            selectedSubtitleIndex = nil
            subtitleDoc = nil
            subtitleText = nil
            if wasBurned {
                let t = currentTime
                Task { await load(startAt: t, audioIndex: selectedAudioIndex, subtitleIndex: -1) }
            }
            return
        }
        if let lang = option.language { settings.preferredSubtitleLanguage = lang }
        if option.isText {
            selectedSubtitleIndex = index
            loadSubtitle(option)
            if wasBurned {
                let t = currentTime
                Task { await load(startAt: t, audioIndex: selectedAudioIndex, subtitleIndex: -1, keepSubtitle: option) }
            }
        } else {
            // Image subtitles (PGS/VobSub): server burns them in.
            let t = currentTime
            Task { await load(startAt: t, audioIndex: selectedAudioIndex, subtitleIndex: index) }
        }
    }

    /// Restarts the stream at a new quality.
    public func setBitrate(_ b: Bitrate) {
        guard b != streamBitrate else { return }
        streamBitrate = b
        guard playMethod != .offline, playMethod != .fromMac else { return }
        let t = currentTime
        Task { await load(startAt: t, audioIndex: selectedAudioIndex, subtitleIndex: burnedInSubtitle, keepSubtitle: currentTextSubtitle) }
    }

    private func applyDefaultSubtitle(preferred: SubtitleOption?) {
        if let preferred, let match = subtitleOptions.first(where: { $0.streamIndex == preferred.streamIndex || ($0.language == preferred.language && $0.label == preferred.label) }) {
            selectedSubtitleIndex = match.streamIndex
            loadSubtitle(match)
            return
        }
        let text = subtitleOptions.filter { $0.isText || usesMPV }
        var pick: SubtitleOption?
        let presetSub = preset?.subtitleLanguage
        if presetSub != "off", presetSub != nil || settings.subtitlesOn {
            let lang = presetSub ?? settings.preferredSubtitleLanguage
            let sdh = DisplayPreferences.shared.preferSDH
            func isSDH(_ o: SubtitleOption) -> Bool {
                let l = o.label.lowercased()
                return l.contains("sdh") || l.contains("cc") || l.contains("hearing") || l.contains("deaf")
            }
            let candidates = text.filter { !$0.isForced }
            let inLang = candidates.filter { !lang.isEmpty && Languages.same($0.language, lang) }
            pick = (sdh ? inLang.first(where: isSDH) : nil) ?? inLang.first
                ?? (sdh ? candidates.first(where: isSDH) : nil) ?? candidates.first
        } else {
            // Forced subs (foreign-language dialogue) always show.
            let audioLang = audioTracks.first { $0.index == selectedAudioIndex }?.language
            pick = text.first { $0.isForced && ($0.language == audioLang || audioLang == nil) }
        }
        selectedSubtitleIndex = pick?.streamIndex
        if let pick { loadSubtitle(pick) } else { subtitleDoc = nil; subtitleText = nil }
    }

    private func loadSubtitle(_ option: SubtitleOption) {
        if let mpv {
            // mpv renders subtitles itself, styled ASS included.
            subtitleDoc = nil
            subtitleText = nil
            let stream = mediaSource?.mediaStreams?.first { $0.index == option.streamIndex }
            if stream?.isExternal != true, let id = mpvTrackId(for: option.streamIndex, type: .subtitle) {
                mpv.selectSubtitle(id)
            } else if let url = option.url {
                mpv.addSubtitle(url, title: option.label)
            }
            return
        }
        guard let url = option.url else { return }
        subtitleDoc = nil
        subtitleText = nil
        Task {
            let data: Data?
            if url.isFileURL { data = try? Data(contentsOf: url) }
            else { data = try? await URLSession.shared.data(from: url).0 }
            guard let data, selectedSubtitleIndex == option.streamIndex else { return }
            let raw = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            let doc = await Task.detached { SubtitleDocument.parse(raw) }.value
            subtitleDoc = doc
            subtitleText = doc.text(at: currentTime - subtitleDelay)
        }
    }

    // Offline audio: use the file's own audio tracks.
    @ObservationIgnored private var localAudioOptions: [Int: AVMediaSelectionOption] = [:]

    private func loadLocalAudioTracks() {
        guard let asset = player.currentItem?.asset else { return }
        Task {
            guard let group = try? await asset.loadMediaSelectionGroup(for: .audible) else { return }
            var tracks: [MediaStream] = []
            var map: [Int: AVMediaSelectionOption] = [:]
            for (i, opt) in group.options.enumerated() {
                var s = MediaStream(index: 1000 + i)
                s.type = .audio
                s.displayTitle = opt.displayName
                s.language = opt.extendedLanguageTag
                tracks.append(s)
                map[1000 + i] = opt
            }
            localAudioOptions = map
            if tracks.count > 1 { audioTracks = tracks }
            // Several languages in the file: start in the preferred one.
            if let lang = preferredAudioLanguage, tracks.count > 1,
               let match = tracks.first(where: { Languages.same($0.language, lang) }), let opt = map[match.index] {
                player.currentItem?.select(opt, in: group)
            }
            if let cur = player.currentItem?.currentMediaSelection.selectedMediaOption(in: group),
               let idx = map.first(where: { $0.value == cur })?.key {
                selectedAudioIndex = idx
            }
        }
    }

    private func selectLocalAudio(_ index: Int) {
        guard let opt = localAudioOptions[index], let asset = player.currentItem?.asset else { return }
        Task {
            guard let group = try? await asset.loadMediaSelectionGroup(for: .audible) else { return }
            player.currentItem?.select(opt, in: group)
            selectedAudioIndex = index
        }
    }

    // MARK: - Segments & up next

    public func skipActiveSegment() {
        guard let seg = activeSegment else { return }
        skippedSegments.insert(seg.id)
        activeSegment = nil
        if seg.type == "Outro", nextEpisode != nil, seg.end >= duration - 5 {
            playNext()
        } else {
            seek(to: seg.end)
        }
    }

    public func dismissUpNext() {
        dismissedUpNext = true
        countdownTask?.cancel()
        upNextCountdown = nil
    }

    public func playNext() {
        guard let next = nextEpisode else { return }
        countdownTask?.cancel()
        upNextCountdown = nil
        Task {
            await reportStopped()
            if let sid = playSessionId, playMethod != .directPlay, playMethod != .offline {
                await client?.stopTranscode(playSessionId: sid)
            }
            item = next
            var fresh = next
            fresh.userData?.playbackPositionTicks = 0
            item = fresh
            mediaSource = nil
            nextEpisode = nil
            segments = []
            activeSegment = nil
            skippedSegments = []
            trickplay = nil
            dismissedUpNext = false
            currentTime = 0
            await load(startAt: 0, audioIndex: nil, subtitleIndex: nil, keepSubtitle: currentTextSubtitle)
            await loadExtras()
        }
    }

    private func updateSegments() {
        let t = currentTime
        let seg = segments.first { t >= $0.start && t < $0.end - 1 && !skippedSegments.contains($0.id) && ["Intro", "Outro", "Recap", "Preview", "Commercial"].contains($0.type) }
        if let seg {
            let introMode = preset?.skipIntros.flatMap(SkipMode.init(rawValue:)) ?? settings.skipIntros
            let mode = seg.type == "Outro" ? settings.skipCredits : introMode
            switch mode {
            case .off: activeSegment = nil
            case .button: if activeSegment != seg { activeSegment = seg }
            case .automatic:
                activeSegment = seg
                skipActiveSegment()
                return
            }
        } else if activeSegment != nil {
            activeSegment = nil
        }

        // Up next: from the credits segment, or the final 30 seconds.
        // (Not while a new episode is still starting: its time and length
        // can briefly be the previous one's.)
        guard nextEpisode != nil, !dismissedUpNext, upNextCountdown == nil, duration > 60,
              !isBuffering, isPlaying else { return }
        let creditsStart = segments.first { $0.type == "Outro" }?.start ?? (duration - 30)
        if t >= creditsStart && t < duration - 1 {
            startCountdown()
        }
    }

    private func startCountdown() {
        upNextCountdown = 10
        countdownTask?.cancel()
        countdownTask = Task {
            while let c = upNextCountdown, c > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                if isPlaying { upNextCountdown = c - 1 }
            }
            if !Task.isCancelled && settings.autoPlayNext { playNext() }
        }
    }

    // MARK: - Trickplay

    @ObservationIgnored private var sheetCache: [URL: CGImage] = [:]

    /// Scrub thumbnail for a title time, decoded and cropped from the tile sheet.
    public func thumbnail(at time: TimeInterval) async -> CGImage? {
        guard let tp = trickplay, let (url, rect) = tp.thumbnail(at: time) else { return nil }
        let sheet: CGImage
        if let cached = sheetCache[url] {
            sheet = cached
        } else {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let src = CGImageSourceCreateWithData(data as CFData, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
            if sheetCache.count > 12 { sheetCache.removeAll() }
            sheetCache[url] = img
            sheet = img
        }
        return sheet.cropping(to: rect)
    }

    /// Chapter name at a time, for the scrubber label.
    public func chapter(at time: TimeInterval) -> String? {
        let chapters = item.chapters ?? []
        return chapters.last { Double($0.startPositionTicks ?? 0) / 10_000_000 <= time }?.name
    }

    // MARK: - Observation

    private func addObservers() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let status = p.timeControlStatus
            Task { @MainActor in
                guard let self, self.mpv == nil else { return }
                self.isPlaying = status == .playing
                self.isBuffering = status == .waitingToPlayAtSpecifiedRate
                await self.reportProgress(force: true)
            }
        })
    }

    private func observeItem(_ playerItem: AVPlayerItem) {
        itemObservations.removeAll()
        itemObservations.append(playerItem.observe(\.status, options: [.new]) { [weak self] it, _ in
            let failed = it.status == .failed
            let message = it.error?.localizedDescription
            Task { @MainActor in
                if failed { self?.errorMessage = message ?? "Playback failed." ; self?.isBuffering = false }
            }
        })
        itemObservations.append(playerItem.observe(\.duration, options: [.new]) { [weak self] it, _ in
            let d = it.duration.seconds
            Task { @MainActor in
                guard let self, d.isFinite, d > 0 else { return }
                // Transcoded streams started mid-way are shorter than the title.
                self.duration = max(d + self.timeOffset, self.item.runtime ?? 0)
            }
        })
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                             object: playerItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleEnd() }
        }
    }

    private func tick(_ time: CMTime) {
        guard mpv == nil, time.isNumeric else { return }
        if let range = player.currentItem?.loadedTimeRanges.last?.timeRangeValue {
            bufferedTime = (range.start + range.duration).seconds + timeOffset
        }
        tick(seconds: time.seconds)
    }

    private func tick(seconds: Double) {
        guard !isScrubbing else { return }
        currentTime = seconds + timeOffset
        if mpv != nil { bufferedTime = currentTime }
        if let deadline = sleepDeadline, Date() >= deadline {
            sleepTimer = .off
            pause()
        }
        NowPlaying.update(self)
        if let doc = subtitleDoc {
            let s = doc.text(at: currentTime - subtitleDelay)
            if s != subtitleText { subtitleText = s }
        }
        updateSegments()
        Task { await reportProgress(force: false) }
    }

    private func handleEnd() {
        if sleepTimer == .endOfItem {
            sleepTimer = .off
            Task { await reportStopped() }
            didFinish = true
            return
        }
        if nextEpisode != nil && settings.autoPlayNext && !dismissedUpNext {
            playNext()
        } else {
            Task { await reportStopped() }
            didFinish = true
        }
    }

    // MARK: - Reporting

    private func report() -> JellyfinClient.PlaybackReport {
        var r = JellyfinClient.PlaybackReport(itemId: item.id)
        r.mediaSourceId = mediaSource?.id
        r.playSessionId = playSessionId
        r.positionTicks = currentTime.ticks
        r.isPaused = !isPlaying
        r.isMuted = isMuted
        r.playMethod = (playMethod == .offline || playMethod == .fromMac ? PlayMethod.directPlay : playMethod)?.rawValue
        r.audioStreamIndex = selectedAudioIndex
        r.subtitleStreamIndex = selectedSubtitleIndex
        return r
    }

    private func reportProgress(force: Bool) async {
        if force { NowPlaying.update(self, force: true) }
        guard currentTime > 0 else { return }
        guard force || Date().timeIntervalSince(lastReport) > 10 else { return }
        lastReport = Date()
        let played = duration > 0 && currentTime / duration > 0.9
        DownloadManager.shared.notePosition(item.id, position: currentTime, played: played)
        guard let client, !Connectivity.shared.isOffline else {
            await OfflineProgressQueue.shared.record(itemId: item.id, position: currentTime, played: played)
            return
        }
        if !hasReportedStart {
            hasReportedStart = true
            await client.reportStart(report())
        } else {
            await client.reportProgress(report())
        }
    }

    private func reportStopped() async {
        DebugLog.write("[Player] stopped \(item.id) at \(Int(currentTime))s method=\(playMethod?.rawValue ?? "-") mpv=\(usesMPV)")
        let played = duration > 0 && currentTime / duration > 0.9
        DownloadManager.shared.notePosition(item.id, position: currentTime, played: played)
        if let client, !Connectivity.shared.isOffline {
            await client.reportStopped(report())
        } else {
            await OfflineProgressQueue.shared.record(itemId: item.id, position: currentTime, played: played)
        }
        LibraryStore.shared.invalidateHome()
        LibraryStore.shared.noteUserDataChanged()
        WatchStats.shared.markStale()
    }

    private func configureAudioSession() {
        #if canImport(UIKit)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }
}
