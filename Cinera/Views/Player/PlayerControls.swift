import SwiftUI
import CineraCore

struct PlayerControls: View {
    let controller: PlayerController
    let pip: PiPState
    @Binding var showInfo: Bool
    @Binding var showTools: Bool
    @Binding var showQueue: Bool
    let close: () -> Void
    let interacted: () -> Void

    var body: some View {
        ZStack {
            LinearGradient(stops: [
                .init(color: .black.opacity(0.7), location: 0),
                .init(color: .clear, location: 0.25),
                .init(color: .clear, location: 0.6),
                .init(color: .black.opacity(0.8), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer()
                bottomBar
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)

            centreButtons
        }
        .foregroundStyle(.white)
    }

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: 16) {
            CircleIcon(system: "xmark", action: close)
            VStack(alignment: .leading, spacing: 2) {
                Text(Fmt.title(controller.item))
                    .font(.headline)
                    .lineLimit(1)
                if controller.item.isEpisode {
                    Text([controller.item.episodeCode, controller.item.name].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }
            Spacer()
            HStack(spacing: 12) {
                if !controller.usesMPV { AirPlayButton().frame(width: 30, height: 30) }
                if SharePlayManager.shared.isEligible && !controller.usesMPV {
                    CircleIcon(system: SharePlayManager.shared.session == nil ? "shareplay" : "shareplay.slash") {
                        if SharePlayManager.shared.session == nil {
                            Task { await SharePlayManager.shared.share(controller.item) }
                        } else {
                            SharePlayManager.shared.leave()
                        }
                        interacted()
                    }
                }
                if pip.isPossible && !controller.usesMPV {
                    CircleIcon(system: pip.isActive ? "pip.exit" : "pip.enter") { pip.toggle(); interacted() }
                }
                if !controller.upcoming.isEmpty {
                    CircleIcon(system: "list.bullet.rectangle") { showQueue = true; interacted() }
                        .accessibilityLabel("Up Next")
                }
                tracksMenu
                settingsMenu
            }
        }
    }

    private var tracksMenu: some View {
        Menu {
            if controller.audioTracks.count > 1 {
                Section("Audio") {
                    ForEach(controller.audioTracks) { t in
                        Button { controller.selectAudio(t.index) } label: {
                            if t.index == controller.selectedAudioIndex { Label(t.label, systemImage: "checkmark") } else { Text(t.label) }
                        }
                    }
                }
            }
            Section("Subtitles") {
                Button { controller.selectSubtitle(nil) } label: {
                    if controller.selectedSubtitleIndex == nil { Label("Off", systemImage: "checkmark") } else { Text("Off") }
                }
                ForEach(controller.subtitleOptions) { s in
                    Button { controller.selectSubtitle(s.streamIndex) } label: {
                        let title = s.label + (s.isForced ? " (Forced)" : "")
                        if s.streamIndex == controller.selectedSubtitleIndex { Label(title, systemImage: "checkmark") } else { Text(title) }
                    }
                }
            }
        } label: {
            CircleIconLabel(system: controller.selectedSubtitleIndex == nil ? "captions.bubble" : "captions.bubble.fill")
        }
        .onTapGesture { interacted() }
    }

    private var settingsMenu: some View {
        Menu {
            if controller.playMethod != .offline {
                Menu {
                    ForEach(Bitrate.allCases) { b in
                        Button { controller.setBitrate(b) } label: {
                            if b == controller.streamBitrate { Label(b.label, systemImage: "checkmark") } else { Text(b.label) }
                        }
                    }
                } label: {
                    Label("Quality: \(controller.streamBitrate == .max ? "Original" : controller.streamBitrate.label)", systemImage: "dial.medium")
                }
            }
            Menu {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { r in
                    Button { controller.rate = Float(r) } label: {
                        let t = r == 1 ? "Normal" : "\(r.formatted())×"
                        if Float(r) == controller.rate { Label(t, systemImage: "checkmark") } else { Text(t) }
                    }
                }
            } label: { Label("Speed", systemImage: "gauge.with.dots.needle.50percent") }
            Button { showTools = true } label: {
                Label(controller.sleepTimer == .off ? "Sleep Timer & Adjustments" : "Sleep Timer On", systemImage: "moon.zzz")
            }
            Button { showInfo = true } label: { Label("Playback Info", systemImage: "info.circle") }
        } label: {
            CircleIconLabel(system: "ellipsis")
        }
    }

    // MARK: Centre

    private var centreButtons: some View {
        HStack(spacing: 56) {
            Button { controller.skipBackward(); interacted() } label: {
                Image(systemName: "gobackward.\(PlaybackSettings.shared.skipBackSeconds)")
                    .font(.system(size: 30, weight: .medium))
                    .frame(width: 64, height: 64)
            }
            Button { controller.togglePlay(); interacted() } label: {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 38, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 84, height: 84)
                    .cineraGlass(in: Circle(), interactive: true)
            }
            Button { controller.skipForward(); interacted() } label: {
                Image(systemName: "goforward.\(PlaybackSettings.shared.skipForwardSeconds)")
                    .font(.system(size: 30, weight: .medium))
                    .frame(width: 64, height: 64)
            }
        }
        .buttonStyle(PressScaleStyle())
        .opacity(controller.isBuffering && !controller.isPlaying ? 0 : 1)
    }

    // MARK: Bottom

    private var bottomBar: some View {
        VStack(spacing: 8) {
            Scrubber(controller: controller, interacted: interacted)
            HStack {
                Text(Fmt.clock(controller.currentTime))
                Spacer()
                if let next = controller.nextEpisode {
                    Button { controller.playNext() } label: {
                        Label("Next Episode", systemImage: "forward.end.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .cineraGlass(in: Capsule(), interactive: true)
                    }
                    .accessibilityHint(next.displayName)
                }
                Spacer()
                Text("-" + Fmt.clock(max(controller.duration - controller.currentTime, 0)))
            }
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.white.opacity(0.85))
        }
    }
}

/// Seek bar with trickplay preview and chapter name.
struct Scrubber: View {
    let controller: PlayerController
    let interacted: () -> Void

    @State private var dragTime: TimeInterval?
    @State private var thumb: CGImage?

    var body: some View {
        GeometryReader { g in
            let duration = max(controller.duration, 1)
            let shown = dragTime ?? controller.currentTime
            let x = g.size.width * shown / duration
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22)).frame(height: dragTime == nil ? 5 : 9)
                Capsule().fill(.white.opacity(0.35))
                    .frame(width: max(g.size.width * min(controller.bufferedTime / duration, 1), 0), height: dragTime == nil ? 5 : 9)
                Capsule().fill(Color.cineraAccent)
                    .frame(width: max(x, 0), height: dragTime == nil ? 5 : 9)
                Circle().fill(.white)
                    .frame(width: dragTime == nil ? 14 : 22)
                    .shadow(radius: 4)
                    .offset(x: x - (dragTime == nil ? 7 : 11))
            }
            .frame(height: 30)
            .contentShape(Rectangle())
            .overlay(alignment: .bottomLeading) {
                if let t = dragTime {
                    preview(time: t)
                        .offset(x: min(max(x - 100, 0), g.size.width - 200), y: -42)
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
                }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    controller.isScrubbing = true
                    let t = min(max(v.location.x / g.size.width, 0), 1) * duration
                    withAnimation(.easeOut(duration: 0.12)) { dragTime = t }
                    interacted()
                }
                .onEnded { _ in
                    if let t = dragTime { controller.seek(to: t) }
                    controller.isScrubbing = false
                    withAnimation(.easeOut(duration: 0.2)) { dragTime = nil }
                    interacted()
                })
            .task(id: dragTime.map { Int($0 / 2) }) {
                guard let t = dragTime else { return }
                thumb = await controller.thumbnail(at: t)
            }
        }
        .frame(height: 30)
        .animation(.spring(duration: 0.25), value: dragTime == nil)
        .sensoryFeedback(.selection, trigger: dragTime.map { Int($0 / 60) })
    }

    private func preview(time: TimeInterval) -> some View {
        VStack(spacing: 6) {
            if controller.trickplay != nil {
                ZStack {
                    Color.black
                    if let thumb { Image(decorative: thumb, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                }
                .frame(width: 200, height: 112)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.4), lineWidth: 1))
            }
            VStack(spacing: 1) {
                Text(Fmt.clock(time)).font(.subheadline.monospacedDigit().weight(.bold))
                if let ch = controller.chapter(at: time) {
                    Text(ch).font(.caption2).lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .cineraGlass(in: Capsule())
        }
        .frame(width: 200)
    }
}

// MARK: - Pieces

struct CircleIcon: View {
    let system: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { CircleIconLabel(system: system) }
            .buttonStyle(PressScaleStyle())
    }
}

struct CircleIconLabel: View {
    let system: String
    var body: some View {
        Image(systemName: system)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .cineraGlass(in: Circle(), interactive: true)
    }
}

struct SkipButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                Image(systemName: "forward.fill")
            }
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 22)
            .frame(height: 48)
            .cineraGlass(in: Capsule(), interactive: true)
        }
        .buttonStyle(PressScaleStyle())
    }
}

struct UpNextCard: View {
    let episode: BaseItem
    let countdown: Int
    let play: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: play) {
                // The whole tile is sized, not just the picture: the shade
                // layer would otherwise spread to fill the player.
                ZStack {
                    ArtworkImage(episode.episodeStillURL(width: 300), maxPixel: 300)
                        .spoilerBlur(episode)
                    Color.black.opacity(0.3)
                    ZStack {
                        Circle().stroke(.white.opacity(0.3), lineWidth: 3)
                        Circle().trim(from: 0, to: CGFloat(10 - countdown) / 10)
                            .stroke(Color.cineraAccent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 1), value: countdown)
                        Image(systemName: "play.fill").font(.headline)
                    }
                    .frame(width: 26, height: 26)
                }
                .frame(width: 88, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(PressScaleStyle())
            VStack(alignment: .leading, spacing: 2) {
                Text("Up Next in \(countdown)").font(.caption2.weight(.semibold)).foregroundStyle(Color.cineraAccent)
                Text(episode.displayName).font(.footnote.weight(.semibold)).lineLimit(1)
                Text(episode.episodeCode ?? "").font(.caption2).foregroundStyle(.white.opacity(0.7))
            }
            .frame(maxWidth: 120, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.8))
                    .frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hide Up Next")
        }
        .padding(6)
        .cineraGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .foregroundStyle(.white)
        .fixedSize()
    }
}

struct PlayerError: View {
    let message: String
    let retry: () -> Void
    let close: () -> Void
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.orange)
            Text("Can't Play This Title").font(.title3.bold())
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("Close", action: close).buttonStyle(.bordered)
                Button("Try Again", action: retry).buttonStyle(.borderedProminent)
            }
        }
        .padding(28)
        .frame(maxWidth: 420)
        .cineraGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .foregroundStyle(.white)
    }
}

struct PlaybackInfoSheet: View {
    let controller: PlayerController
    var body: some View {
        NavigationStack {
            List {
                let src = controller.mediaSource
                LabeledContent("Method", value: (controller.playMethod?.label ?? "—") + (controller.usesMPV ? " · mpv" : ""))
                LabeledContent("Container", value: src?.container?.uppercased() ?? "—")
                if let v = src?.videoStream {
                    LabeledContent("Video", value: [v.codec?.uppercased(), v.width.flatMap { w in v.height.map { "\(w)×\($0)" } }, v.videoRangeType].compactMap { $0 }.joined(separator: " · "))
                }
                if let a = controller.audioTracks.first(where: { $0.index == controller.selectedAudioIndex }) {
                    LabeledContent("Audio", value: a.label)
                }
                if let br = src?.bitrate {
                    LabeledContent("Source Bitrate", value: String(format: "%.1f Mbps", Double(br) / 1_000_000))
                }
                LabeledContent("Max Bitrate", value: controller.streamBitrate.label)
                LabeledContent("HDR Output", value: controller.isHDRContent && PlaybackSettings.shared.hdrEnabled ? "On" : "Off")
            }
            .navigationTitle("Playback Info")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Upcoming episodes (or the rest of a playlist), to jump to any of them.
struct UpNextQueueSheet: View {
    let controller: PlayerController
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List(controller.upcoming) { item in
                Button {
                    dismiss()
                    controller.jump(to: item)
                } label: {
                    HStack(spacing: 12) {
                        ArtworkImage(item.episodeStillURL(width: 300), maxPixel: 300)
                            .spoilerBlur(item)
                            .frame(width: 100, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.displayName).font(.subheadline.weight(.semibold)).lineLimit(2)
                            Text([item.episodeCode, Fmt.runtime(item.runtime)].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "play.fill").font(.caption).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .navigationTitle("Up Next")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}
