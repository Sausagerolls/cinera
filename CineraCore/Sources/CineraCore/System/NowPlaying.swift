import Foundation
import MediaPlayer
import AVFoundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Lock Screen, Control Centre, AirPods and Mac media-key integration.
@MainActor
enum NowPlaying {
    private static weak var controller: PlayerController?
    private static var registered = false
    private static var lastUpdate = Date.distantPast
    private static var artworkFor: String?
    private static var artwork: MPMediaItemArtwork?

    static func attach(_ c: PlayerController) {
        controller = c
        registerCommands()
        lastUpdate = .distantPast
    }

    /// Playback ended: give up the system media controls entirely, so
    /// Control Centre (and the Mac's Now Playing) drops Cinera instead of
    /// showing an empty entry labelled with the bundle id.
    static func clear() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        #endif
        controller = nil
        artworkFor = nil
        artwork = nil
        unregisterCommands()
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private static func unregisterCommands() {
        guard registered else { return }
        registered = false
        let c = MPRemoteCommandCenter.shared()
        for cmd in [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand, c.skipForwardCommand,
                    c.skipBackwardCommand, c.changePlaybackPositionCommand, c.nextTrackCommand] as [MPRemoteCommand] {
            cmd.removeTarget(nil)
        }
    }

    /// Called from the player's tick; throttled. The system extrapolates
    /// elapsed time from the rate between updates.
    static func update(_ c: PlayerController, force: Bool = false) {
        guard controller === c else { return }
        guard force || Date().timeIntervalSince(lastUpdate) > 2 else { return }
        lastUpdate = Date()
        let item = c.item
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.isEpisode ? item.displayName : Fmt.title(item),
            MPMediaItemPropertyPlaybackDuration: c.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: c.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: c.isPlaying ? Double(c.rate) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: c.isLive,
        ]
        if c.isLive, let p = c.liveProgram { info[MPMediaItemPropertyArtist] = p.name }
        if item.isEpisode {
            info[MPMediaItemPropertyArtist] = [item.seriesName, item.episodeCode].compactMap { $0 }.joined(separator: " · ")
        } else if let y = item.productionYear {
            info[MPMediaItemPropertyArtist] = String(y)
        }
        if let artwork, artworkFor == item.id { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = c.isPlaying ? .playing : .paused
        #endif
        if artworkFor != item.id { loadArtwork(item) }

        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = c.nextEpisode != nil
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: PlaybackSettings.shared.skipForwardSeconds)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: PlaybackSettings.shared.skipBackSeconds)]
    }

    private static func loadArtwork(_ item: BaseItem) {
        artworkFor = item.id
        guard let url = item.imageURL(.thumb, width: 600) ?? item.imageURL(.primary, width: 600) else { return }
        Task {
            guard let cg = await ImageLoader.shared.image(for: url, maxPixel: 600), artworkFor == item.id else { return }
            #if canImport(UIKit)
            let image = UIImage(cgImage: cg)
            #else
            let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            #endif
            artwork = MPMediaItemArtwork(boundsSize: CGSize(width: cg.width, height: cg.height)) { _ in image }
            if let c = controller { update(c, force: true) }
        }
    }

    private static func registerCommands() {
        guard !registered else { return }
        registered = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { _ in
            MainActor.assumeIsolated { controller?.play() }
            return controller == nil ? .noActionableNowPlayingItem : .success
        }
        center.pauseCommand.addTarget { _ in
            MainActor.assumeIsolated { controller?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { _ in
            MainActor.assumeIsolated { controller?.togglePlay() }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: 30)]
        center.skipForwardCommand.addTarget { _ in
            MainActor.assumeIsolated { controller?.skipForward() }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: 10)]
        center.skipBackwardCommand.addTarget { _ in
            MainActor.assumeIsolated { controller?.skipBackward() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            MainActor.assumeIsolated { controller?.seek(to: t) }
            return .success
        }
        center.nextTrackCommand.addTarget { _ in
            MainActor.assumeIsolated { controller?.playNext() }
            return .success
        }
        center.previousTrackCommand.isEnabled = false
    }
}
