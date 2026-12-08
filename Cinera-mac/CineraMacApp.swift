import SwiftUI
import AppKit
import CineraCore

@main
struct CineraMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Cinera", id: "main") {
            MacRootView()
                .tint(Color.cineraAccent)
                .frame(minWidth: 960, minHeight: 620)
        }
        .defaultSize(width: 1360, height: 860)
        .handlesExternalEvents(matching: ["*"])
        .windowToolbarStyle(.unified)
        .commands {
            SidebarCommands()
            PlaybackCommands()
            CommandGroup(replacing: .newItem) {}
        }

        WindowGroup("Player", id: "player", for: PlayRequest.self) { $request in
            if let request {
                MacPlayerWindow(request: request)
                    .preferredColorScheme(.dark)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 720)
        .windowResizability(.contentMinSize)

        Settings {
            MacSettingsView()
                .tint(Color.cineraAccent)
        }
    }
}

final class MacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            Theme.shared.applyAppearance()
            MacAppIcon.apply()
            ShareServer.shared.startAutomatically()
            _ = DownloadManager.shared
            Connectivity.shared.recheck()
        }
    }

    // Handoff from iPhone or iPad. SwiftUI's onContinueUserActivity doesn't
    // receive Handoff reliably on macOS, so the app delegate takes it.
    func application(_ application: NSApplication, willContinueUserActivityWithType userActivityType: String) -> Bool {
        userActivityType == Handoff.activityType
    }

    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard userActivity.activityType == Handoff.activityType else { return false }
        return MainActor.assumeIsolated {
            NSApp.activate()
            return DeepLink.shared.handle(handoff: userActivity)
        }
    }

    func application(_ application: NSApplication, didFailToContinueUserActivityWithType userActivityType: String, error: any Error) {
        MainActor.assumeIsolated { DebugLog.write("[Handoff] failed \(userActivityType): \(error.localizedDescription)") }
    }

    @MainActor private static var watchingVolumes = false
    @MainActor private static var statsTimer: Timer?
    @MainActor private static var rulesTimer: Timer?

    func applicationDidResignActive(_ notification: Notification) {
        Task { @MainActor in ParentalControls.shared.lock() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task { @MainActor in
            DownloadManager.shared.refreshFolders()
            Task { await WatchStats.shared.refreshIfNeeded() }
            // Sync rules: also checked when the server says items were added;
            // this catches anything missed while the connection was down.
            if Self.rulesTimer == nil {
                Self.rulesTimer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { _ in
                    Task { @MainActor in await DownloadManager.shared.applyRules() }
                }
            }
            if Self.statsTimer == nil {
                Self.statsTimer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { _ in
                    Task { @MainActor in await WatchStats.shared.refreshIfNeeded() }
                }
            }
            if !Self.watchingVolumes {
                Self.watchingVolumes = true
                let nc = NSWorkspace.shared.notificationCenter
                for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
                    nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                        MainActor.assumeIsolated { DownloadManager.shared.refreshFolders() }
                    }
                }
            }
            LibraryStore.shared.refreshIfStale()
            Connectivity.shared.recheck()
            await OfflineProgressQueue.shared.flush()
            await DownloadManager.shared.applyRules()
        }
    }
}

/// What a player window plays. Each request opens its own window.
struct PlayRequest: Codable, Hashable {
    var item: BaseItem
    var startAt: TimeInterval?
    var queue: [BaseItem] = []
    var nonce = UUID()
}

/// Environment action that opens a player window.
struct PlayAction {
    var handler: (PlayRequest) -> Void = { _ in }
    func callAsFunction(_ item: BaseItem, from start: TimeInterval? = nil) { handler(PlayRequest(item: item, startAt: start)) }
    /// Plays `items` in order from `index` (a playlist).
    func queue(_ all: [BaseItem], at index: Int = 0) {
        // Songs in a mixed playlist are skipped (Cinera plays video).
        guard all.indices.contains(index) else { return }
        let start = all[index]
        let items = all.filter(\.isPlayable)
        guard let i = items.firstIndex(where: { $0.id == start.id }) ?? items.indices.first else { return }
        handler(PlayRequest(item: items[i], startAt: nil, queue: items))
    }
}

private struct PlayActionKey: EnvironmentKey {
    static let defaultValue = PlayAction()
}

extension EnvironmentValues {
    var play: PlayAction {
        get { self[PlayActionKey.self] }
        set { self[PlayActionKey.self] = newValue }
    }
}

// MARK: - Menu commands

struct PlayerFocusKey: FocusedValueKey {
    typealias Value = PlayerController
}

extension FocusedValues {
    var player: PlayerController? {
        get { self[PlayerFocusKey.self] }
        set { self[PlayerFocusKey.self] = newValue }
    }
}

struct PlaybackCommands: Commands {
    @FocusedValue(\.player) private var player

    var body: some Commands {
        CommandMenu("Playback") {
            Button(player?.isPlaying == true ? "Pause" : "Play") { player?.togglePlay() }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(player == nil)
            Divider()
            Button("Skip Back") { player?.skipBackward() }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(player == nil)
            Button("Skip Forward") { player?.skipForward() }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(player == nil)
            Button("Skip Intro or Credits") { player?.skipActiveSegment() }
                .keyboardShortcut("s", modifiers: [])
                .disabled(player?.activeSegment == nil)
            Button(player?.showStats == true ? "Hide Playback Statistics" : "Show Playback Statistics") { player?.showStats.toggle() }
                .keyboardShortcut("i", modifiers: [.command])
                .disabled(player == nil)
            Button("Next Episode") { player?.playNext() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(player?.nextEpisode == nil)
            Divider()
            Button("Volume Up") { if let p = player { p.volume += 0.1 } }
                .keyboardShortcut(.upArrow, modifiers: [])
                .disabled(player == nil)
            Button("Volume Down") { if let p = player { p.volume -= 0.1 } }
                .keyboardShortcut(.downArrow, modifiers: [])
                .disabled(player == nil)
            Button("Mute") { if let p = player { p.isMuted.toggle() } }
                .keyboardShortcut("m", modifiers: [])
                .disabled(player == nil)
            Divider()
            Button("Subtitles Off") { player?.selectSubtitle(nil) }
                .disabled(player?.selectedSubtitleIndex == nil)
        }
    }
}

// MARK: - Shared Mac styling

extension View {
    /// Soft dark fade under a transparent window toolbar, so its title and
    /// buttons stay readable over artwork and over content scrolling beneath.
    func toolbarScrim(_ enabled: Bool = true) -> some View {
        overlay(alignment: .top) {
            if enabled {
                // Page colour, so the toolbar's own text (dark in light
                // mode, light in dark mode) reads over pictures and content.
                LinearGradient(stops: [
                    .init(color: Color.cineraBase.opacity(0.85), location: 0),
                    .init(color: Color.cineraBase.opacity(0.6), location: 0.35),
                    .init(color: Color.cineraBase.opacity(0.22), location: 0.7),
                    .init(color: Color.cineraBase.opacity(0), location: 1),
                ], startPoint: .top, endPoint: .bottom)
                .overlay {
                    // Stronger into the top corners, so the picture melts
                    // into the window edge and sidebar instead of a hard corner.
                    // Just the top-left corner, where the picture meets the
                    // sidebar and window edge.
                    RadialGradient(colors: [Color.cineraBase.opacity(0.95), Color.cineraBase.opacity(0.5), Color.cineraBase.opacity(0)],
                                   center: .topLeading, startRadius: 0, endRadius: 110)
                }
                .frame(height: 150)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
            }
        }
    }

    /// Lifts a card slightly under the pointer.
    func hoverLift(_ scale: CGFloat = 1.04) -> some View { modifier(HoverLift(scale: scale)) }
}

private struct HoverLift: ViewModifier {
    let scale: CGFloat
    @State private var hovering = false
    func body(content: Content) -> some View {
        content
            .scaleEffect(hovering && !DisplayPreferences.shared.motionReduced ? scale : 1)
            .shadow(color: .black.opacity(hovering ? 0.45 : 0), radius: hovering ? 16 : 0, y: hovering ? 8 : 0)
            .animation(.spring(duration: 0.3, bounce: 0.25), value: hovering)
            .onHover { hovering = $0 }
    }
}

/// Mac apps can't swap their Finder icon, so the chosen icon is applied to
/// the Dock while Cinera runs. Falls back to the default if Pro lapses.
enum MacAppIcon {
    @MainActor static func apply() {
        var choice = AppIconChoice.saved
        if choice.requiresPro && !ProStore.shared.isPro { choice = .sunset }
        NSApp.applicationIconImage = choice == .sunset ? nil : NSImage(named: choice.dockAsset)
    }
}
