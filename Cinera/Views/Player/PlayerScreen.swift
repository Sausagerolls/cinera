import SwiftUI
import AVKit
import CineraCore

/// Full-screen video player for iPhone and iPad.
struct PlayerScreen: View {
    let item: BaseItem
    let startAt: TimeInterval?

    @State private var controller: PlayerController
    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var fill = false
    @State private var pip: PiPState
    @State private var showInfo = false
    @State private var showTools = false
    @State private var showQueue = false
    @State private var showSubtitleSearch = false
    @State private var showSyncPlay = false
    @State private var leavingForPiP = false
    @State private var closing = false
    private let resuming: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(PlayerPresenter.self) private var presenter

    init(item: BaseItem, startAt: TimeInterval?, queue: [BaseItem] = [],
         resume: (controller: PlayerController, pip: PiPState)? = nil) {
        self.item = item
        self.startAt = startAt
        if let resume {
            _controller = State(initialValue: resume.controller)
            _pip = State(initialValue: resume.pip)
            resuming = true
        } else {
            let c = PlayerController(item: item)
            c.queue = queue
            _controller = State(initialValue: c)
            _pip = State(initialValue: PiPState())
            resuming = false
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            Group {
                if let mpv = controller.mpv {
                    MPVSurface(engine: mpv)
                } else {
                    VideoSurface(player: controller.player, fill: fill, pip: pip)
                }
            }
                .ignoresSafeArea()
                .allowsHitTesting(false)

            PlayerGestureLayer(controller: controller, fill: $fill, tap: toggleControls, close: close)
                .ignoresSafeArea()

            SubtitleOverlay(text: controller.subtitleText, raised: controlsVisible)
                .ignoresSafeArea()

            if controller.isBuffering && controller.errorMessage == nil {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                    .allowsHitTesting(false)
            }

            if controlsVisible {
                PlayerControls(controller: controller, pip: pip, showInfo: $showInfo, showTools: $showTools, showQueue: $showQueue, showSubtitleSearch: $showSubtitleSearch, showSyncPlay: $showSyncPlay,
                               close: close, interacted: scheduleHide)
                    .transition(.opacity)
            }

            VStack {
                QualitySuggestionBanner(controller: controller)
                Spacer()
            }
            .padding(.top, 64)
            .padding(.horizontal, 16)
            .animation(.snappy, value: controller.qualitySuggestion)

            if SyncPlayManager.shared.isActive {
                VStack {
                    HStack { Spacer(); SyncPlayBadge() }
                    Spacer()
                }
                .padding(.top, 72)
                .padding(.horizontal, 16)
                .allowsHitTesting(false)
            }

            if controller.showStats {
                VStack {
                    HStack { PlaybackStatsOverlay(controller: controller); Spacer(minLength: 0) }
                    Spacer()
                }
                .padding(.top, 72)
                .padding(.horizontal, 16)
                .transition(.opacity)
            }

            VStack {
                Spacer()
                HStack(alignment: .bottom) {
                    Spacer()
                    if let seg = controller.activeSegment, controller.upNextCountdown == nil {
                        SkipButton(title: seg.skipLabel) { controller.skipActiveSegment() }
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                    if let next = controller.nextEpisode, let count = controller.upNextCountdown {
                        UpNextCard(episode: next, countdown: count,
                                   play: { controller.playNext() }, dismiss: { controller.dismissUpNext() })
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .padding(.trailing, 28)
                .padding(.bottom, controlsVisible ? 110 : 36)
            }
            .animation(.spring(duration: 0.4), value: controller.activeSegment)
            .animation(.spring(duration: 0.4), value: controller.upNextCountdown == nil)
            .animation(.easeInOut(duration: 0.25), value: controlsVisible)

            if let error = controller.errorMessage {
                PlayerError(message: error, retry: {
                    Task { await controller.start(at: controller.currentTime) }
                }, close: close)
            }
        }
        .statusBarHidden(!controlsVisible)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showTools) { PlayerToolsSheet(controller: controller).presentationDetents([.medium, .large]) }
        .sheet(isPresented: $showQueue) { UpNextQueueSheet(controller: controller).presentationDetents([.medium, .large]) }
        .sheet(isPresented: $showSyncPlay) { SyncPlaySheet().presentationDetents([.medium, .large]) }
        .sheet(isPresented: $showSubtitleSearch) { SubtitleSearchView(controller: controller).presentationDetents([.medium, .large]) }
        .onAppear {
            AppDelegate.setOrientation(.landscape)
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .task {
            // Picture in picture: close the full-screen player and carry on
            // in the floating window.
            pip.onStart = {
                leavingForPiP = true
                presenter.park(controller, pip)
                dismiss()
            }
            if !resuming { await controller.start(at: startAt) }
            scheduleHide()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            AppDelegate.setOrientation(.portrait)
            // Swiped closed while not in PiP: stop like the close button.
            if !closing && !leavingForPiP && !pip.isActive && !controller.didFinish {
                Task { await controller.stop() }
            }
        }
        .onChange(of: controller.didFinish) { _, done in if done { close() } }
        .onChange(of: controller.isPlaying) { _, playing in
            if playing { scheduleHide() } else { hideTask?.cancel(); withAnimation { controlsVisible = true } }
        }
    }

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.25)) { controlsVisible.toggle() }
        if controlsVisible { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "shotKeepControls") { return }   // App Store screenshots
        #endif
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, controller.isPlaying, !controller.isScrubbing else { return }
            withAnimation(.easeInOut(duration: 0.35)) { controlsVisible = false }
        }
    }

    private func close() {
        closing = true
        Task {
            await controller.stop()
            dismiss()
        }
    }
}

// MARK: - Video surface

@Observable
final class PiPState: NSObject, AVPictureInPictureControllerDelegate {
    var controller: AVPictureInPictureController?
    var isActive = false
    var isPossible = false
    /// The video view, kept alive so PiP continues after the player closes.
    @ObservationIgnored var layerView: VideoSurface.LayerView?
    @ObservationIgnored var onStart: (() -> Void)?
    @ObservationIgnored var onRestore: ((@escaping (Bool) -> Void) -> Void)?
    @ObservationIgnored var onClosed: (() -> Void)?
    @ObservationIgnored private var restoring = false

    func toggle() {
        guard let c = controller else { return }
        c.isPictureInPictureActive ? c.stopPictureInPicture() : c.startPictureInPicture()
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) {
        isActive = true
        onStart?()
    }

    func pictureInPictureController(_ c: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        restoring = true
        if let onRestore { onRestore(done) } else { done(true) }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        isActive = false
        if !restoring { onClosed?() }
        restoring = false
    }
}

/// AVPlayerLayer host. AVPlayerLayer renders HDR / Dolby Vision on capable
/// displays automatically.
struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer
    let fill: Bool
    let pip: PiPState

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        // Reopened from PiP: reuse the same view so the video carries on.
        if let existing = pip.layerView { return existing }
        let v = LayerView()
        pip.layerView = v
        v.backgroundColor = .black
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        if AVPictureInPictureController.isPictureInPictureSupported(),
           let c = AVPictureInPictureController(playerLayer: v.playerLayer) {
            c.canStartPictureInPictureAutomaticallyFromInline = true
            c.delegate = pip
            pip.controller = c
            pip.isPossible = true
        }
        return v
    }

    func updateUIView(_ v: LayerView, context: Context) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.25)
        v.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        CATransaction.commit()
    }
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = UIColor(Color.cineraAccent)
        v.prioritizesVideoDevices = true
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// Hosts mpv's Metal layer.
struct MPVSurface: UIViewRepresentable {
    let engine: MPVEngine

    final class HostView: UIView {
        var engine: MPVEngine? {
            didSet {
                oldValue?.layer.removeFromSuperlayer()
                if let engine { layer.addSublayer(engine.layer); setNeedsLayout() }
            }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            engine?.layer.fit(to: bounds, scale: window?.screen.scale ?? UIScreen.main.scale)
        }
    }

    func makeUIView(context: Context) -> HostView {
        let v = HostView()
        v.backgroundColor = .black
        v.engine = engine
        return v
    }

    func updateUIView(_ v: HostView, context: Context) {
        if v.engine !== engine { v.engine = engine }
    }
}

/// Touch controls over the video:
/// double-tap left/right edges to skip, double-tap centre to fill/fit,
/// drag up/down on the left for brightness and on the right for volume,
/// drag down from the middle to close, pinch to fill.
struct PlayerGestureLayer: View {
    let controller: PlayerController
    @Binding var fill: Bool
    let tap: () -> Void
    let close: () -> Void

    @State private var skipFlash: (forward: Bool, amount: Int)?
    @State private var flashTask: Task<Void, Never>?
    @State private var level: (icon: String, value: Double)?
    @State private var dragStart: (side: Int, value: Double)?
    @State private var dismissOffset: CGFloat = 0

    var body: some View {
        GeometryReader { g in
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2, coordinateSpace: .local) { p in
                    let third = g.size.width / 3
                    if p.x < third { skip(forward: false) }
                    else if p.x > third * 2 { skip(forward: true) }
                    else { withAnimation(.easeInOut(duration: 0.25)) { fill.toggle() } }
                }
                .onTapGesture { tap() }
                .gesture(DragGesture(minimumDistance: 18).onChanged { v in drag(v, size: g.size) }.onEnded { v in endDrag(v) })
                .simultaneousGesture(MagnifyGesture().onEnded { v in
                    withAnimation(.easeInOut(duration: 0.25)) { fill = v.magnification > 1 }
                })
                .overlay(alignment: .leading) { flash(forward: false).frame(width: g.size.width / 3) }
                .overlay(alignment: .trailing) { flash(forward: true).frame(width: g.size.width / 3) }
                .overlay {
                    if let level {
                        HStack(spacing: 10) {
                            Image(systemName: level.icon).frame(width: 22)
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.25))
                                Capsule().fill(.white).frame(width: 140 * level.value)
                            }
                            .frame(width: 140, height: 6)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .cineraGlass(in: Capsule())
                        .transition(.opacity)
                    }
                }
                .offset(y: dismissOffset)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: skipFlash?.amount)
    }

    @ViewBuilder
    private func flash(forward: Bool) -> some View {
        if let f = skipFlash, f.forward == forward {
            VStack(spacing: 6) {
                Image(systemName: forward ? "goforward" : "gobackward").font(.title.weight(.semibold))
                Text("\(forward ? "+" : "−")\(f.amount)s").font(.headline.monospacedDigit())
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RadialGradient(colors: [.white.opacity(0.18), .clear], center: .center, startRadius: 0, endRadius: 220))
            .transition(.opacity)
            .allowsHitTesting(false)
        }
    }

    private func skip(forward: Bool) {
        let step = forward ? PlaybackSettings.shared.skipForwardSeconds : PlaybackSettings.shared.skipBackSeconds
        let total = (skipFlash?.forward == forward ? skipFlash!.amount : 0) + step
        forward ? controller.skipForward() : controller.skipBackward()
        withAnimation(.easeOut(duration: 0.15)) { skipFlash = (forward, total) }
        flashTask?.cancel()
        flashTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { skipFlash = nil }
        }
    }

    private func drag(_ v: DragGesture.Value, size: CGSize) {
        let dx = v.translation.width, dy = v.translation.height
        guard abs(dy) > abs(dx) else { return }
        let x = v.startLocation.x
        if dragStart == nil {
            if x < size.width * 0.3 { dragStart = (0, Double(UIScreen.main.brightness)) }
            else if x > size.width * 0.7 { dragStart = (1, Double(controller.volume)) }
            else { dragStart = (2, 0) }
        }
        guard let start = dragStart else { return }
        switch start.side {
        case 0:
            let v = min(max(start.value - dy / (size.height * 0.7), 0), 1)
            UIScreen.main.brightness = v
            level = ("sun.max.fill", v)
        case 1:
            let v = min(max(start.value - dy / (size.height * 0.7), 0), 1)
            controller.volume = Float(v)
            level = (v == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", v)
        default:
            dismissOffset = max(dy, 0) * 0.5
        }
    }

    private func endDrag(_ v: DragGesture.Value) {
        if dragStart?.side == 2 && v.translation.height > 140 {
            close()
        }
        withAnimation(.spring(duration: 0.3)) { dismissOffset = 0 }
        dragStart = nil
        withAnimation(.easeOut(duration: 0.4).delay(0.4)) { level = nil }
    }
}

/// Sleep timer, sync offsets and (Pro) audio and picture tools.
struct PlayerToolsSheet: View {
    let controller: PlayerController
    @State private var showPaywall = false

    var body: some View {
        @Bindable var c = controller
        @Bindable var px = PlayerPreferences.shared
        let pro = ProStore.shared.isPro
        NavigationStack {
            Form {
                Section("Sleep Timer") {
                    Picker("Stop Playing", selection: $c.sleepTimer) {
                        ForEach(SleepTimer.choices, id: \.self) { Text($0.label).tag($0) }
                    }
                    if let r = controller.sleepRemaining {
                        Text("Pausing in \(Fmt.clock(r))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Sync") {
                    Stepper(value: $c.subtitleDelay, in: -10...10, step: 0.1) {
                        LabeledContent("Subtitle Delay", value: String(format: "%+.1fs", controller.subtitleDelay))
                    }
                    if controller.usesMPV {
                        Stepper(value: $c.audioDelay, in: -5...5, step: 0.05) {
                            LabeledContent("Audio Delay", value: String(format: "%+.2fs", controller.audioDelay))
                        }
                    }
                }
                Section {
                    Toggle("Dialogue Boost", isOn: proBinding($px.dialogueBoost))
                    Toggle("Night Mode", isOn: proBinding($px.nightMode))
                } header: {
                    HStack { Text("Audio"); if !pro { ProBadge() } }
                } footer: {
                    Text("Dialogue Boost lifts voices. Night Mode turns down booming bass and lifts voices, so you can keep the volume low. Audio and picture tools play through mpv.")
                }
                Section {
                    slider("Brightness", proBinding($px.brightness))
                    slider("Contrast", proBinding($px.contrast))
                    slider("Saturation", proBinding($px.saturation))
                    slider("Gamma", proBinding($px.gamma))
                    Toggle("Reduce Banding", isOn: proBinding($px.deband))
                    Toggle("High-Quality Scaling", isOn: proBinding($px.highQualityScaling))
                    if pro && px.pictureToolsOn { Button("Reset Picture") { px.resetPicture(); controller.refreshTools() } }
                } header: {
                    HStack { Text("Picture"); if !pro { ProBadge() } }
                }
                Section {
                    Picker("AI Upscaling", selection: proBinding($px.upscaler)) {
                        ForEach(AIUpscaler.allCases) { Text($0.label).tag($0) }
                    }
                    if px.upscaler != .off {
                        Picker("Detail Boost", selection: proBinding($px.detailBoost)) {
                            ForEach(DetailBoost.allCases) { Text($0.label).tag($0) }
                        }
                        @Bindable var c = controller
                        Toggle("Show Original (Compare)", isOn: $c.showOriginal)
                    }
                } header: {
                    HStack { Text("AI Upscaling"); if !pro { ProBadge() } }
                } footer: {
                    Text(px.upscaler.detail + " The AI model rebuilds detail when the video is shown larger than its own size; Detail Boost sharpens on top. Show Original turns both off for a moment so you can compare. Uses more battery.")
                }
            }
            .navigationTitle("Adjustments")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showPaywall) { PaywallView() }
        }
        .preferredColorScheme(.dark)
    }

    private func slider(_ title: String, _ value: Binding<Double>) -> some View {
        VStack(alignment: .leading) {
            LabeledContent(title, value: String(Int(value.wrappedValue)))
            Slider(value: value, in: -50...50, step: 1)
        }
    }

    private func proBinding<T>(_ b: Binding<T>) -> Binding<T> {
        Binding(get: { b.wrappedValue }, set: { v in
            if ProStore.shared.isPro { b.wrappedValue = v; controller.refreshTools() } else { showPaywall = true }
        })
    }
}
