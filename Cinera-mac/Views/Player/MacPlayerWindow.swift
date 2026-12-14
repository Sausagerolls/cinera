import SwiftUI
import AVKit
import AppKit
import CineraCore

/// One player window. Hover to show controls; keyboard shortcuts via the
/// Playback menu; double-click for full screen.
struct MacPlayerWindow: View {
    let request: PlayRequest
    /// Set when playing inside the main window rather than its own window.
    var onClose: (() -> Void)? = nil

    @State private var controller: PlayerController
    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var window: NSWindow?
    @State private var isFullScreen = false
    @State private var pip = MacPiP()
    @State private var fill = false
    @State private var keyMonitor: Any?
    /// How far the full-screen title bar (and menu bar) reaches down over the
    /// player while the pointer at the top of the screen reveals it.
    @State private var titlebarInset: CGFloat = 0
    @State private var showSubtitleSearch = false
    @Environment(\.dismiss) private var dismiss

    init(request: PlayRequest, onClose: (() -> Void)? = nil) {
        self.request = request
        self.onClose = onClose
        let c = PlayerController(item: request.item)
        c.queue = request.queue
        _controller = State(initialValue: c)
    }

    var body: some View {
        ZStack {
            Color.black
            Group {
                if let mpv = controller.mpv {
                    MacMPVSurface(engine: mpv)
                } else {
                    MacVideoSurface(player: controller.player, fill: fill, pip: pip)
                }
            }
                .onTapGesture(count: 2) { window?.toggleFullScreen(nil) }
                .onTapGesture { controller.togglePlay() }

            SubtitleOverlay(text: controller.subtitleText, raised: controlsVisible)

            if controller.isBuffering && controller.errorMessage == nil {
                ProgressView().controlSize(.large).allowsHitTesting(false)
            }

            VStack {
                QualitySuggestionBanner(controller: controller)
                Spacer()
            }
            .padding(.top, 60 + titlebarInset)
            .animation(.snappy, value: controller.qualitySuggestion)

            if SyncPlayManager.shared.isActive && controlsVisible {
                VStack {
                    HStack { Spacer(); SyncPlayBadge() }
                    Spacer()
                }
                .padding(.top, 24 + titlebarInset)
                .padding(.horizontal, 18)
                .allowsHitTesting(false)
            }

            if controller.showStats {
                VStack {
                    HStack { PlaybackStatsOverlay(controller: controller); Spacer(minLength: 0) }
                    Spacer()
                }
                .padding(.top, 70 + titlebarInset)
                .padding(.horizontal, 18)
                .transition(.opacity)
            }

            if controlsVisible {
                MacPlayerControls(controller: controller, pip: pip, fill: $fill,
                                  showSubtitleSearch: $showSubtitleSearch,
                                  isFullScreen: isFullScreen,
                                  topInset: titlebarInset,
                                  toggleFullScreen: { window?.toggleFullScreen(nil) },
                                  close: onClose.map { _ in { close() } })
                    .transition(.opacity)
            }

            VStack {
                Spacer()
                HStack {
                    Spacer()
                    if let seg = controller.activeSegment, controller.upNextCountdown == nil {
                        Button { controller.skipActiveSegment() } label: {
                            Label(seg.skipLabel, systemImage: "forward.fill")
                                .font(.headline).padding(.horizontal, 22).frame(height: 44)
                                .cineraGlass(in: Capsule(), interactive: true)
                        }
                        .buttonStyle(PressScaleStyle())
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                    if let next = controller.nextEpisode, let c = controller.upNextCountdown {
                        MacUpNext(episode: next, countdown: c, play: { controller.playNext() }, hide: { controller.dismissUpNext() })
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .padding(.trailing, 30)
                .padding(.bottom, controlsVisible ? 120 : 40)
            }
            .animation(.spring(duration: 0.4), value: controller.activeSegment)
            .animation(.spring(duration: 0.4), value: controller.upNextCountdown == nil)

            if let error = controller.errorMessage {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.orange)
                    Text("Can't Play This Title").font(.title3.bold())
                    Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    HStack {
                        Button("Close") { close() }
                        Button("Try Again") { Task { await controller.start(at: controller.currentTime) } }
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(28)
                .frame(maxWidth: 440)
                .cineraGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
        .foregroundStyle(.white)
        .ignoresSafeArea()
        .frame(minWidth: 640, minHeight: 360)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { n in
            if (n.object as? NSWindow) === window { isFullScreen = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { n in
            if (n.object as? NSWindow) === window { isFullScreen = false }
        }
        .background(WindowAccessor { w in
            window = w
            isFullScreen = w.styleMask.contains(.fullScreen)
            guard onClose == nil else {
                // In-window player: keep the window's close/minimise/zoom
                // buttons even though the toolbar is hidden over the video.
                MacWindowButtons.show(in: w)
                return
            }
            w.title = Fmt.title(request.item)
            w.contentAspectRatio = NSSize(width: 16, height: 9)
            w.isMovableByWindowBackground = true
            w.backgroundColor = .black
        })
        .onContinuousHover { phase in
            if case .active = phase { reveal() }
        }
        .focusedSceneValue(\.player, controller)
        .task {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "shotStats") { controller.showStats = true }
            #endif
            await controller.start(at: request.startAt)
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "shotFullscreen") {
                try? await Task.sleep(for: .seconds(5))
                let w = window ?? NSApp.windows.first { $0.isVisible && $0.contentView != nil }
                DebugLog.write("[SelfTest] full screen toggle on \(w == nil ? "no window" : "window")")
                w?.toggleFullScreen(nil)
            }
            if let out = UserDefaults.standard.string(forKey: "shotMPVShot") {
                try? await Task.sleep(for: .seconds(3))
                controller.pause()
                try? await Task.sleep(for: .seconds(1))
                controller.mpv?.debugScreenshot(to: out)
                DebugLog.write("[SelfTest] mpv screenshot \(out) deband=\(PlayerPreferences.shared.deband) hq=\(PlayerPreferences.shared.highQualityScaling)")
            }
            if let dir = UserDefaults.standard.string(forKey: "shotUpscaleCompare") { await debugUpscaleCompare(dir) }
            if UserDefaults.standard.bool(forKey: "shotTitlebarProbe") { await debugTitlebarProbe() }
            if UserDefaults.standard.bool(forKey: "shotAudioStats") {
                try? await Task.sleep(for: .seconds(4))
                var samples: [Double] = []
                for _ in 0..<20 {
                    try? await Task.sleep(for: .seconds(1))
                    if let r = controller.debugAudioRMS(), r.isFinite { samples.append(r) }
                }
                let px = PlayerPreferences.shared
                let avg = samples.isEmpty ? .nan : samples.reduce(0, +) / Double(samples.count)
                DebugLog.write("[SelfTest] ao=\(controller.mpv?.string("current-ao") ?? "none") pos=\(controller.mpv?.double("time-pos") ?? -1) audio dialogue=\(px.dialogueBoost) night=\(px.nightMode) pro=\(ProStore.shared.isPro) mpv=\(controller.usesMPV) samples=\(samples.count) RMS \(String(format: "%.1f", avg)) dB min \(String(format: "%.1f", samples.min() ?? .nan)) max \(String(format: "%.1f", samples.max() ?? .nan))")
            }
            if UserDefaults.standard.bool(forKey: "shotStalls") {
                try? await Task.sleep(for: .seconds(6))
                controller.debugSimulateStalls()
                DebugLog.write("[SelfTest] quality suggestion: \(controller.qualitySuggestion?.label ?? "none")")
            }
            #endif
            reveal()
            #if DEBUG
            let stopAfter = UserDefaults.standard.double(forKey: "shotStopAfter")
            if stopAfter > 0 {
                try? await Task.sleep(for: .seconds(stopAfter))
                close()
            }
            #endif
        }
        .onAppear { installKeyMonitor() }
        // Full screen: follow the title bar macOS slides down from the top,
        // moving the back button and title below it rather than under it.
        .task(id: isFullScreen) {
            guard isFullScreen else {
                if titlebarInset != 0 { titlebarInset = 0 }
                return
            }
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "shotNoTitlebarFollow") { return }
            #endif
            while !Task.isCancelled {
                let inset = revealedTitlebarHeight()
                if abs(inset - titlebarInset) > 0.5 {
                    let wasShown = titlebarInset > 0
                    withAnimation(.easeOut(duration: 0.12)) { titlebarInset = inset }
                    if inset > 0, !wasShown {
                        reveal()
                        if onClose != nil, let window { MacWindowButtons.show(in: window); MacWindowButtons.setVisible(true, in: window) }
                    } else if inset == 0, wasShown {
                        reveal()   // restart the timer that hides the controls
                    }
                }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        .onDisappear {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
            Task { await controller.stop() }
        }
        .onChange(of: controller.didFinish) { _, done in if done { close() } }
        .sheet(isPresented: $showSubtitleSearch) { SubtitleSearchView(controller: controller).holdsPlayerControls() }
        .onExitCommand { if onClose != nil { close() } }
        .onChange(of: controller.item.id) { _, _ in if onClose == nil { window?.title = Fmt.title(controller.item) } }
        // Paused: show the controls. Playing again (e.g. headphones back in):
        // start the timer that hides them.
        .onChange(of: controller.isPlaying) { _, _ in reveal() }
        // macOS rebuilds the title bar on entering or leaving full screen.
        .onChange(of: isFullScreen) { _, _ in
            guard onClose != nil else { return }
            for delay in [0.05, 0.4, 1.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    if let window {
                        MacWindowButtons.show(in: window)
                        MacWindowButtons.setVisible(controlsVisible, in: window)
                    }
                }
            }
        }
        // Fill (zoom) for mpv: crop to the window instead of letterboxing.
        .onChange(of: fill, initial: true) { _, f in controller.mpv?.setProperty("panscan", f ? "1.0" : "0.0") }
        .onChange(of: controller.usesMPV) { _, _ in controller.mpv?.setProperty("panscan", fill ? "1.0" : "0.0") }
        .onChange(of: PlayerOverlayState.shared.isBusy) { _, busy in if !busy { reveal() } }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
            PlayerOverlayState.shared.menus += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
            PlayerOverlayState.shared.menus = max(PlayerOverlayState.shared.menus - 1, 0)
        }
        // In-window player: traffic lights come and go with the controls.
        .onChange(of: controlsVisible) { _, shown in
            if onClose != nil, let window { MacWindowButtons.setVisible(shown, in: window) }
        }
    }


    #if DEBUG
    /// Same paused frame with each upscaler setting, in one session.
    private func debugUpscaleCompare(_ dir: String) async {
            // Same paused frame, every upscaler, one session.
            try? await Task.sleep(for: .seconds(6))
            controller.pause()
            try? await Task.sleep(for: .seconds(1))
            let runs: [(String, AIUpscaler, DetailBoost)] = [("off", .off, .off), ("liveAction", .liveAction, .off),
                                                             ("liveMedium", .liveAction, .medium), ("liveHigh", .liveAction, .high),
                                                             ("animation", .animation, .medium)]
            for (name, m, boost) in runs {
                let chain = DetailBoost.mpvChain(m, boost: boost)
                controller.mpv?.setProperty("glsl-shader-opts", chain.opts)
                controller.mpv?.setProperty("glsl-shaders", chain.shaders)
                try? await Task.sleep(for: .seconds(2))
                controller.mpv?.debugScreenshot(to: dir + "/ab-\(name).png")
                let m = name
                let passes = controller.mpv?.string("vo-passes") ?? "nil"
                let descs = passes.components(separatedBy: "\"desc\":").dropFirst().map { $0.split(separator: ",").first.map(String.init) ?? "" }
                DebugLog.write("[SelfTest] \(m) shaders=\(controller.mpv?.string("glsl-shaders") ?? "nil") passes=\(descs.joined(separator: " | ").prefix(900))")
            }
            DebugLog.write("[SelfTest] upscale compare saved to \(dir)")
    }
    #endif

    /// Space, arrows and M straight to the player. The Playback menu's
    /// shortcuts depend on SwiftUI's focused value, which can be missing, and a
    /// control clicked last keeps keyboard focus and takes Space for itself.
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let window, event.window === window, window.attachedSheet == nil,
                  !(window.firstResponder is NSText),
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
            else { return event }
            switch event.keyCode {
            case 49: controller.togglePlay()                 // Space
            case 123: controller.skipBackward()              // Left
            case 124: controller.skipForward()               // Right
            case 126: controller.volume += 0.1               // Up
            case 125: controller.volume -= 0.1               // Down
            case 46: controller.isMuted.toggle()             // M
            default: return event
            }
            reveal()
            return nil
        }
    }

    private func close() {
        if let onClose {
            if window?.styleMask.contains(.fullScreen) == true { window?.toggleFullScreen(nil) }
            NSCursor.unhide()
            Task { await controller.stop() }
            onClose()
        } else {
            window?.close()
        }
    }

    #if DEBUG
    private func debugTitlebarProbe() async {
        func dump(_ v: NSView, _ depth: Int) -> String {
            var out = String(repeating: "  ", count: depth) + "\(type(of: v)) \(v.frame) hidden=\(v.isHidden) alpha=\(v.alphaValue)\n"
            for s in v.subviews { out += dump(s, depth + 1) }
            return out
        }
        for i in 0..<60 {
            try? await Task.sleep(for: .seconds(0.5))
            guard let w = window, let b = w.standardWindowButton(.closeButton), let bw = b.window else { continue }
            DebugLog.write("[Probe] \(i) mouse=\(NSEvent.mouseLocation) inset=\(titlebarInset) ctl=\(controlsVisible) main=\(w.frame) screen=\(w.screen?.frame ?? .zero) bw=\(type(of: bw)) \(bw.frame) same=\(bw === w) btnScreen=\(bw.convertToScreen(b.convert(b.bounds, to: nil)))")
            if i == 16 || i == 40, let root = bw.contentView?.superview ?? bw.contentView { DebugLog.write("[Probe] tree\n" + dump(root, 0)) }
        }
    }
    #endif

    /// In full screen the traffic lights live in a separate title-bar window
    /// above the screen; while revealed it overlaps the top of the player.
    private func revealedTitlebarHeight() -> CGFloat {
        guard let window, window.styleMask.contains(.fullScreen),
              let barWindow = window.standardWindowButton(.closeButton)?.window,
              barWindow !== window, barWindow.isVisible
        else { return 0 }
        let overlap = window.frame.maxY - barWindow.frame.minY
        return overlap < 1 ? 0 : min(overlap.rounded(), 200)
    }

    private func reveal() {
        if !controlsVisible { withAnimation(.easeOut(duration: 0.2)) { controlsVisible = true } }
        NSCursor.unhide()
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "shotKeepControls") { return }   // App Store screenshots
            #endif
            guard !Task.isCancelled, controller.isPlaying, !controller.isScrubbing else { return }
            // A menu or popover is open (tracks, settings, tools, queue):
            // keep the controls until it closes.
            if PlayerOverlayState.shared.isBusy { return }
            // Full-screen title bar showing: keep the controls with it.
            if titlebarInset > 0 { return }
            withAnimation(.easeInOut(duration: 0.4)) { controlsVisible = false }
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }
}

// MARK: - Controls

struct MacPlayerControls: View {
    let controller: PlayerController
    let pip: MacPiP
    @Binding var fill: Bool
    @Binding var showSubtitleSearch: Bool
    var isFullScreen = false
    /// Room for the full-screen title bar while it is revealed.
    var topInset: CGFloat = 0
    let toggleFullScreen: () -> Void
    var close: (() -> Void)? = nil
    @State private var showTools = false
    @State private var showQueue = false

    var body: some View {
        VStack {
            HStack(spacing: 14) {
                if let close {
                    Button(action: close) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .bold))
                            .frame(width: 34, height: 34)
                            .cineraGlass(in: Circle(), interactive: true)
                            .contentShape(Circle())
                    }
                    .buttonStyle(PlayerIconButtonStyle())
                    .help("Back (Esc)")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(Fmt.title(controller.item)).font(.title3.weight(.semibold))
                    if controller.item.isEpisode {
                        Text([controller.item.episodeCode, controller.item.name].compactMap { $0 }.joined(separator: " · "))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                Spacer()
            }
            // Windowed, the in-window player leaves room for the traffic
            // lights beside the back button. In full screen they sit in the
            // title bar that slides down, and `topInset` moves the row below it.
            .padding(.leading, close != nil && !isFullScreen ? 84 : 28)
            .padding(.trailing, 28)
            .padding(.top, topInset > 0 ? topInset + 14 : (close != nil && !isFullScreen ? 14 : 38))
            .background(LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))

            Spacer()

            VStack(spacing: 10) {
                if controller.isLive {
                    LiveProgramBar(controller: controller)
                } else {
                    MacScrubber(controller: controller)
                }
                HStack(spacing: 18) {
                    if !controller.isLive {
                    Button { controller.skipBackward() } label: { Image(systemName: "gobackward.\(PlaybackSettings.shared.skipBackSeconds)") }
                        .help("Skip Back (←)")
                    }
                    Button { controller.togglePlay() } label: {
                        Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 24, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 30)
                    }
                    .help("Play/Pause (Space)")
                    if !controller.isLive {
                    Button { controller.skipForward() } label: { Image(systemName: "goforward.\(PlaybackSettings.shared.skipForwardSeconds)") }
                        .help("Skip Forward (→)")
                    }
                    if controller.nextEpisode != nil {
                        Button { controller.playNext() } label: { Image(systemName: "forward.end.fill") }.help("Next Episode")
                    }
                    if !controller.isLive {
                    Text("\(Fmt.clock(controller.currentTime)) / \(Fmt.clock(controller.duration))")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.8))
                    }
                    Spacer()
                    VolumeControl(controller: controller)
                    Button { showTools.toggle() } label: {
                        Image(systemName: controller.sleepTimer == .off ? "slider.horizontal.3" : "moon.zzz.fill")
                    }
                    .help("Adjustments & Playback Info")
                    .popover(isPresented: $showTools, arrowEdge: .top) { MacPlayerTools(controller: controller).holdsPlayerControls() }
                    if !controller.upcoming.isEmpty {
                        Button { showQueue.toggle() } label: { Image(systemName: "list.bullet.rectangle") }
                            .help("Up Next")
                            .popover(isPresented: $showQueue, arrowEdge: .top) {
                                MacUpNextQueue(items: controller.upcoming) { item in
                                    showQueue = false
                                    controller.jump(to: item)
                                }
                                .holdsPlayerControls()
                            }
                    }
                    tracksMenu
                    qualityMenu
                    if SharePlayManager.shared.isEligible && !controller.usesMPV {
                        Button {
                            if SharePlayManager.shared.session == nil { Task { await SharePlayManager.shared.share(controller.item) } }
                            else { SharePlayManager.shared.leave() }
                        } label: { Image(systemName: SharePlayManager.shared.session == nil ? "shareplay" : "shareplay.slash") }
                        .help("Watch Together with SharePlay")
                    }
                    if pip.isPossible && !controller.usesMPV {
                        Button { pip.toggle() } label: { Image(systemName: "pip.enter") }.help("Picture in Picture")
                    }
                    Button { withAnimation { fill.toggle() } } label: {
                        Image(systemName: fill ? "rectangle.arrowtriangle.2.inward" : "rectangle.arrowtriangle.2.outward")
                    }
                    .help(fill ? "Fit" : "Fill")
                    Button(action: toggleFullScreen) {
                        Image(systemName: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }
                    .help(isFullScreen ? "Exit Full Screen (double-click)" : "Full Screen (double-click)")
                }
                .font(.system(size: 17, weight: .semibold))
                .buttonStyle(PlayerIconButtonStyle())
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .cineraGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 24)
            .padding(.bottom, 22)
        }
    }

    private var tracksMenu: some View {
        Menu {
            if controller.audioTracks.count > 1 {
                Section("Audio") {
                    ForEach(controller.audioTracks) { t in
                        Toggle(t.label, isOn: Binding(get: { t.index == controller.selectedAudioIndex }, set: { _ in controller.selectAudio(t.index) }))
                    }
                }
            }
            Section("Subtitles") {
                Toggle("Off", isOn: Binding(get: { controller.selectedSubtitleIndex == nil }, set: { _ in controller.selectSubtitle(nil) }))
                ForEach(controller.subtitleOptions) { s in
                    Toggle(s.label + (s.isForced ? " (Forced)" : ""),
                           isOn: Binding(get: { s.streamIndex == controller.selectedSubtitleIndex }, set: { _ in controller.selectSubtitle(s.streamIndex) }))
                }
                Button("Add Subtitles\u{2026}") { showSubtitleSearch = true }
            }
        } label: {
            Image(systemName: controller.selectedSubtitleIndex == nil ? "captions.bubble" : "captions.bubble.fill")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Audio & Subtitles")
    }

    private var qualityMenu: some View {
        Menu {
            if controller.playMethod != .offline {
                Section("Quality") {
                    ForEach(Bitrate.allCases) { b in
                        Toggle(b.label, isOn: Binding(get: { b == controller.streamBitrate }, set: { _ in controller.setBitrate(b) }))
                    }
                }
            }
            Section("Speed") {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { r in
                    Toggle(r == 1 ? "Normal" : "\(r.formatted())×",
                           isOn: Binding(get: { controller.rate == Float(r) }, set: { _ in controller.rate = Float(r) }))
                }
            }
            Section("Sleep Timer") {
                ForEach(SleepTimer.choices, id: \.self) { t in
                    Toggle(t.label, isOn: Binding(get: { controller.sleepTimer == t }, set: { _ in controller.sleepTimer = t }))
                }
            }
        } label: { Image(systemName: "gearshape") }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Quality & Speed")
    }
}

/// Sync offsets, Pro audio/picture tools and playback details.
struct MacPlayerTools: View {
    let controller: PlayerController
    @State private var paywall = false
    @State private var syncPlay = false

    var body: some View {
        @Bindable var c = controller
        @Bindable var px = PlayerPreferences.shared
        let pro = ProStore.shared.isPro
        Form {
            Section("Playback") {
                Toggle("Statistics over video", isOn: $c.showStats)
                if !Connectivity.shared.isOffline || SyncPlayManager.shared.isActive {
                    Button(SyncPlayManager.shared.isActive ? "SyncPlay Group\u{2026}" : "SyncPlay\u{2026}") { syncPlay = true }
                }
                info("Method", (controller.playMethod?.label ?? "—") + (controller.usesMPV ? " · mpv" : ""))
                if let src = controller.mediaSource {
                    info("Container", src.container?.uppercased() ?? "—")
                    if let v = src.videoStream {
                        info("Video", [v.codec?.uppercased(), v.width.flatMap { w in v.height.map { "\(w)×\($0)" } }, v.videoRangeType].compactMap { $0 }.joined(separator: " · "))
                    }
                    if let a = controller.audioTracks.first(where: { $0.index == controller.selectedAudioIndex }) { info("Audio", a.label) }
                    if let br = src.bitrate { info("Bitrate", String(format: "%.1f Mbps", Double(br) / 1_000_000)) }
                }
                if let r = controller.sleepRemaining { info("Sleep", "Pausing in " + Fmt.clock(r)) }
            }
            Section("Sync") {
                Stepper(value: $c.subtitleDelay, in: -10...10, step: 0.1) {
                    info("Subtitle delay", String(format: "%+.1fs", controller.subtitleDelay))
                }
                if controller.usesMPV {
                    Stepper(value: $c.audioDelay, in: -5...5, step: 0.05) {
                        info("Audio delay", String(format: "%+.2fs", controller.audioDelay))
                    }
                }
            }
            Section {
                Toggle("Dialogue boost", isOn: gate($px.dialogueBoost))
                Toggle("Night mode", isOn: gate($px.nightMode))
                slider("Brightness", gate($px.brightness))
                slider("Contrast", gate($px.contrast))
                slider("Saturation", gate($px.saturation))
                slider("Gamma", gate($px.gamma))
                Toggle("Reduce banding", isOn: gate($px.deband))
                Toggle("High-quality scaling", isOn: gate($px.highQualityScaling))
                Picker("AI upscaling", selection: gate($px.upscaler)) {
                    ForEach(AIUpscaler.allCases) { Text($0.label).tag($0) }
                }
                .help(px.upscaler.detail + " Works when the video is shown larger than its own size.")
                if px.upscaler != .off {
                    Picker("Detail boost", selection: gate($px.detailBoost)) {
                        ForEach(DetailBoost.allCases) { Text($0.label).tag($0) }
                    }
                    @Bindable var c = controller
                    Toggle("Show original (compare)", isOn: $c.showOriginal)
                }
                if pro && px.pictureToolsOn { Button("Reset picture") { px.resetPicture(); controller.refreshTools() } }
            } header: {
                HStack { Text("Audio & Picture"); if !pro { ProBadge() } }
            } footer: {
                Text("Dialogue boost lifts voices. Night mode turns down booming bass and lifts voices, so you can keep the volume low. These tools play through mpv.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 360, height: 560)
        .sheet(isPresented: $paywall) { MacPaywall() }
        .sheet(isPresented: $syncPlay) { SyncPlaySheet() }
    }

    private func info(_ k: String, _ v: String) -> some View {
        LabeledContent(k) { Text(v).foregroundStyle(.secondary).textSelection(.enabled) }
    }

    private func slider(_ title: String, _ v: Binding<Double>) -> some View {
        LabeledContent(title) {
            Slider(value: v, in: -50...50, step: 1).frame(width: 160)
            Text(String(Int(v.wrappedValue))).monospacedDigit().frame(width: 30, alignment: .trailing)
        }
    }

    private func gate<T>(_ b: Binding<T>) -> Binding<T> {
        Binding(get: { b.wrappedValue }, set: { v in
            if ProStore.shared.isPro { b.wrappedValue = v; controller.refreshTools() } else { paywall = true }
        })
    }
}

struct VolumeControl: View {
    let controller: PlayerController
    @State private var volume: Float = 1

    var body: some View {
        HStack(spacing: 6) {
            Button { controller.isMuted.toggle(); volume = controller.isMuted ? 0 : controller.volume } label: {
                Image(systemName: controller.isMuted || volume == 0 ? "speaker.slash.fill" : volume < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill")
                    .frame(width: 24)
            }
            Slider(value: Binding(get: { Double(volume) }, set: { volume = Float($0); controller.volume = Float($0); controller.isMuted = false }), in: 0...1)
                .frame(width: 90)
                .controlSize(.small)
        }
        .onAppear { volume = controller.volume }
    }
}

struct MacScrubber: View {
    let controller: PlayerController
    @State private var hoverX: CGFloat?
    @State private var dragging = false
    @State private var thumb: CGImage?

    var body: some View {
        GeometryReader { g in
            let duration = max(controller.duration, 1)
            let x = g.size.width * controller.currentTime / duration
            let hoverTime = hoverX.map { min(max($0 / g.size.width, 0), 1) * duration }
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                Capsule().fill(.white.opacity(0.3)).frame(width: max(g.size.width * min(controller.bufferedTime / duration, 1), 0))
                Capsule().fill(Color.cineraAccent).frame(width: max(x, 0))
                Circle().fill(.white).frame(width: hoverX != nil ? 14 : 0).offset(x: x - 7)
            }
            .frame(height: hoverX != nil ? 7 : 4)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): hoverX = p.x
                case .ended: if !dragging { hoverX = nil }
                }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    dragging = true
                    controller.isScrubbing = true
                    hoverX = v.location.x
                }
                .onEnded { v in
                    controller.seek(to: min(max(v.location.x / g.size.width, 0), 1) * duration)
                    controller.isScrubbing = false
                    dragging = false
                })
            .overlay(alignment: .bottomLeading) {
                if let hx = hoverX, let t = hoverTime {
                    VStack(spacing: 6) {
                        if controller.trickplay != nil {
                            ZStack {
                                Color.black
                                if let thumb { Image(decorative: thumb, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                            }
                            .frame(width: 220, height: 124)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.35)))
                        }
                        VStack(spacing: 0) {
                            Text(Fmt.clock(t)).font(.callout.monospacedDigit().weight(.bold))
                            if let ch = controller.chapter(at: t) { Text(ch).font(.caption2).lineLimit(1) }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(.black.opacity(0.7), in: Capsule())
                    }
                    .frame(width: 220)
                    .offset(x: min(max(hx - 110, 0), g.size.width - 220), y: -24)
                    .allowsHitTesting(false)
                    .task(id: Int(t / 2)) { thumb = await controller.thumbnail(at: t) }
                }
            }
        }
        .frame(height: 16)
        .animation(.easeOut(duration: 0.15), value: hoverX == nil)
    }
}

struct MacUpNext: View {
    let episode: BaseItem
    let countdown: Int
    let play: () -> Void
    let hide: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Button(action: play) {
                // The whole tile is sized, not just the picture: the shade
                // layer would otherwise spread to fill the player.
                ZStack {
                    ArtworkImage(episode.episodeStillURL(width: 300), maxPixel: 300).spoilerBlur(episode)
                    Color.black.opacity(0.3)
                    Image(systemName: "play.fill").font(.headline)
                }
                .frame(width: 96, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            VStack(alignment: .leading, spacing: 2) {
                Text("Up Next in \(countdown)").font(.caption2.weight(.bold)).foregroundStyle(Color.cineraAccent)
                Text(episode.displayName).font(.callout.weight(.semibold)).lineLimit(1)
                Text(episode.episodeCode ?? "").font(.caption2).foregroundStyle(.white.opacity(0.7))
            }
            .frame(maxWidth: 130, alignment: .leading)
            Button(action: hide) {
                Image(systemName: "xmark").font(.caption.weight(.bold))
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Hide Up Next")
        }
        .padding(8)
        .fixedSize()
        .cineraGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - AppKit bridges

@Observable
final class MacPiP: NSObject, AVPictureInPictureControllerDelegate {
    var controller: AVPictureInPictureController?
    var isPossible = false
    func toggle() {
        guard let c = controller else { return }
        c.isPictureInPictureActive ? c.stopPictureInPicture() : c.startPictureInPicture()
    }
}

/// Layer-backed view hosting AVPlayerLayer (HDR/EDR handled by the layer).
struct MacVideoSurface: NSViewRepresentable {
    let player: AVPlayer
    let fill: Bool
    let pip: MacPiP

    final class LayerView: NSView {
        let playerLayer = AVPlayerLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer = CALayer()
            layer?.backgroundColor = NSColor.black.cgColor
            layer?.addSublayer(playerLayer)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> LayerView {
        let v = LayerView()
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        if AVPictureInPictureController.isPictureInPictureSupported(),
           let c = AVPictureInPictureController(playerLayer: v.playerLayer) {
            c.delegate = pip
            pip.controller = c
            pip.isPossible = true
        }
        return v
    }

    func updateNSView(_ v: LayerView, context: Context) {
        v.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }
}

/// Hosts mpv's Metal layer.
struct MacMPVSurface: NSViewRepresentable {
    let engine: MPVEngine

    final class HostView: NSView {
        var engine: MPVEngine? {
            didSet {
                oldValue?.layer.removeFromSuperlayer()
                if let engine { layer?.addSublayer(engine.layer); needsLayout = true }
            }
        }
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer = CALayer()
            layer?.backgroundColor = NSColor.black.cgColor
        }
        required init?(coder: NSCoder) { fatalError() }
        private var lastSize: CGSize = .zero
        private var observers: [NSObjectProtocol] = []
        private var wakeObserver: NSObjectProtocol?

        override func layout() {
            super.layout()
            refit()
        }
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            needsLayout = true
        }
        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            refit(force: true)
        }

        /// Sizes mpv's drawing surface to the view and has mpv redraw at it.
        private func refit(force: Bool = false) {
            guard let engine else { return }
            let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            engine.layer.fit(to: bounds, scale: scale)
            let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            if force || size != lastSize {
                lastSize = size
                engine.redrawForResize()
            }
        }

        /// Full screen, resizing, display changes and waking from sleep can
        /// leave the surface at an old size: check again once things settle.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
            observers = []
            wakeObserver = nil
            guard let window else { return }
            let names: [Notification.Name] = [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
                                              NSWindow.didEndLiveResizeNotification, NSWindow.didChangeScreenNotification,
                                              NSWindow.didChangeBackingPropertiesNotification, NSWindow.didResizeNotification]
            for n in names {
                observers.append(NotificationCenter.default.addObserver(forName: n, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.settle() }
                })
            }
            observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.settle() }
            })
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.settle() }
            }
        }

        private func settle() {
            refit(force: true)
            for delay in [0.15, 0.5, 1.2] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.refit(force: true) }
            }
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
            if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        }
    }

    func makeNSView(context: Context) -> HostView {
        let v = HostView()
        v.engine = engine
        return v
    }

    func updateNSView(_ v: HostView, context: Context) {
        if v.engine !== engine { v.engine = engine }
    }
}

/// Hands back the hosting NSWindow once the view is in one.
struct WindowAccessor: NSViewRepresentable {
    let configure: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { if let w = v.window { configure(w) } }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Player buttons: the whole padded area is clickable, not just the glyph.
struct PlayerIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: 30, minHeight: 30)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

enum MacWindowButtons {
    /// Title-bar views hidden while the in-window player shows, to restore.
    nonisolated(unsafe) private static var hidden: [NSView] = []
    /// The window's own setting, to put back after the player.
    nonisolated(unsafe) private static var wasTransparent: Bool?

    /// Shows only the traffic lights over the video: unhides the title bar
    /// that holds them, but hides everything else in it (sidebar button,
    /// page title, toolbar items).
    @MainActor static func show(in window: NSWindow) {
        // No title-bar background over the video: in full screen macOS
        // otherwise slides down a thick grey bar with the traffic lights.
        if wasTransparent == nil { wasTransparent = window.titlebarAppearsTransparent }
        window.titlebarAppearsTransparent = true
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window.standardWindowButton($0) }
        guard let bar = buttons.first?.superview else { return }
        var v: NSView? = bar
        while let view = v, view !== window.contentView, !(view is NSVisualEffectView) {
            view.isHidden = false
            view.alphaValue = 1
            v = view.superview
        }
        for sub in bar.subviews where !buttons.contains(where: { $0 === sub }) && !sub.isHidden {
            sub.isHidden = true
            hidden.append(sub)
        }
        // The bar's own background (glass in full screen), so only the
        // traffic lights show over the video.
        var container: NSView? = bar
        while let c = container, !String(describing: type(of: c)).contains("TitlebarContainer") { container = c.superview }
        for sub in container?.subviews ?? [] where String(describing: type(of: sub)).contains("TitlebarBackground") && !sub.isHidden {
            sub.isHidden = true
            hidden.append(sub)
        }
        buttons.forEach { $0.isHidden = false }
    }

    /// Fades the traffic lights in or out with the player controls.
    @MainActor static func setVisible(_ visible: Bool, in window: NSWindow) {
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window.standardWindowButton($0) }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = visible ? 0.2 : 0.4
            buttons.forEach { $0.animator().alphaValue = visible ? 1 : 0 }
        }
    }

    /// Puts back what `show` hid (call when the player closes).
    @MainActor static func restore() {
        hidden.forEach { $0.isHidden = false }
        hidden.removeAll()
        if let w = NSApp.keyWindow ?? NSApp.mainWindow {
            if let was = wasTransparent { w.titlebarAppearsTransparent = was }
            wasTransparent = nil
            [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .compactMap { w.standardWindowButton($0) }.forEach { $0.alphaValue = 1 }
        }
    }
}

/// Upcoming episodes (or the rest of a playlist), to jump to any of them.
struct MacUpNextQueue: View {
    let items: [BaseItem]
    let play: (BaseItem) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Up Next").font(.headline).padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(items) { item in
                        Button { play(item) } label: {
                            HStack(spacing: 12) {
                                ArtworkImage(item.episodeStillURL(width: 300), maxPixel: 300)
                                    .spoilerBlur(item)
                                    .frame(width: 96, height: 54)
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.displayName).font(.callout.weight(.semibold)).lineLimit(1)
                                    Text([item.episodeCode, Fmt.runtime(item.runtime)].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "play.fill").font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6).padding(.bottom, 10)
            }
            .frame(maxHeight: 420)
        }
        .frame(width: 380)
    }
}

/// Whether a menu or popover is open over the player, so the controls stay.
@MainActor
@Observable
final class PlayerOverlayState {
    static let shared = PlayerOverlayState()
    var menus = 0
    var popovers = 0
    var isBusy: Bool { menus > 0 || popovers > 0 }
}

extension View {
    /// Keeps the player controls up while this popover content is shown.
    func holdsPlayerControls() -> some View {
        onAppear { PlayerOverlayState.shared.popovers += 1 }
            .onDisappear { PlayerOverlayState.shared.popovers = max(PlayerOverlayState.shared.popovers - 1, 0) }
    }
}
