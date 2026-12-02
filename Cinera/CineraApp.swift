import SwiftUI
import BackgroundTasks
import CineraCore

@main
struct CineraApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var presenter = PlayerPresenter()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if ProStore.previewMode != nil { PaywallView() } else {
                    RootView().task {
                        // App Store screenshots: sign in to a demo server.
                        if let server = UserDefaults.standard.string(forKey: "shotServer"),
                           Session.shared.current == nil, let url = URL(string: server) {
                            try? await Session.shared.signIn(server: url, serverName: nil,
                                username: UserDefaults.standard.string(forKey: "shotUser") ?? "demo", password: "")
                        }
                    }
                }
                #else
                RootView()
                #endif
            }
                .environment(presenter)
                .tint(Color.cineraAccent)
        }
        .onChange(of: ProStore.shared.isPro) { _, pro in
            if pro { ShareClient.shared.start() } else { ShareClient.shared.stop(forget: true) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                ParentalControls.shared.lock()
                DownloadManager.shared.appWillLeaveForeground()
                AppDelegate.scheduleSmartSync()
                ShareClient.shared.stop()
            }
            if phase == .active {
                ShareClient.shared.start()
                LibraryStore.shared.refreshIfStale()
                Task { await WatchStats.shared.refreshIfNeeded() }
                Connectivity.shared.recheck()
                Task {
                    await OfflineProgressQueue.shared.flush()
                    await DownloadManager.shared.applyRules()
                }
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Interface orientations currently allowed. The player switches this to
    /// landscape on iPhone; the rest of the app is portrait there.
    nonisolated(unsafe) static var orientationLock: UIInterfaceOrientationMask = .allButUpsideDown

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientationLock
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        MainActor.assumeIsolated {
            DownloadManager.shared.backgroundCompletionHandler = completionHandler
            DownloadActivityController.shared.refresh()
        }
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        if UIDevice.current.userInterfaceIdiom == .phone { Self.orientationLock = .portrait }
        _ = MainActor.assumeIsolated { DownloadManager.shared }   // reattach background downloads
        MainActor.assumeIsolated { DownloadActivityController.shared.start() }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.smartSyncTask, using: nil) { task in
            Self.scheduleSmartSync()
            let work = Task { @MainActor in
                await DownloadManager.shared.applyRules()
                await WatchStats.shared.refreshIfNeeded(maxAge: 6 * 3600)
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
        return true
    }

    static let smartSyncTask = "com.giantmushroom.cinera.smartsync"

    /// Lets iOS run Smart Sync overnight while plugged in.
    static func scheduleSmartSync() {
        let req = BGProcessingTaskRequest(identifier: smartSyncTask)
        req.requiresNetworkConnectivity = true
        req.requiresExternalPower = MainActor.assumeIsolated { DownloadManager.shared.syncOnlyWhenCharging }
        req.earliestBeginDate = Date().addingTimeInterval(60 * 60)
        try? BGTaskScheduler.shared.submit(req)
    }

    @MainActor
    static func setOrientation(_ mask: UIInterfaceOrientationMask) {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        orientationLock = mask
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            ws.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
            ws.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }
}

/// Opens the full-screen player from anywhere.
@MainActor
@Observable
final class PlayerPresenter {
    struct Request: Identifiable {
        let id = UUID()
        let item: BaseItem
        let startAt: TimeInterval?
        var queue: [BaseItem] = []
        /// Reopening a player that's carrying on in picture in picture.
        var resume: (controller: PlayerController, pip: PiPState)?
    }

    var request: Request?
    /// Playback carrying on in picture in picture after the player closed.
    private var parked: (controller: PlayerController, pip: PiPState)?

    func play(_ item: BaseItem, from start: TimeInterval? = nil) {
        endPictureInPicture()
        request = Request(item: item, startAt: start)
    }

    /// Plays `items` in order starting at `index` (a playlist).
    func play(queue all: [BaseItem], at index: Int = 0) {
        // Songs in a mixed playlist are skipped (Cinera plays video).
        guard all.indices.contains(index) else { return }
        let start = all[index]
        let items = all.filter(\.isPlayable)
        guard let i = items.firstIndex(where: { $0.id == start.id }) ?? items.indices.first else { return }
        endPictureInPicture()
        request = Request(item: items[i], startAt: nil, queue: items)
    }

    /// The player closed because picture in picture started: keep playback
    /// alive, reopen the player if PiP asks to go back to full screen, and
    /// stop everything if the PiP window is closed.
    func park(_ controller: PlayerController, _ pip: PiPState) {
        parked = (controller, pip)
        pip.onRestore = { [weak self] done in
            guard let self else { done(false); return }
            self.parked = nil
            self.request = Request(item: controller.item, startAt: nil, resume: (controller, pip))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { done(true) }
        }
        pip.onClosed = { [weak self] in
            self?.parked = nil
            Task { await controller.stop() }
        }
    }

    private func endPictureInPicture() {
        guard let p = parked else { return }
        parked = nil
        p.pip.onClosed = nil
        p.pip.controller?.stopPictureInPicture()
        Task { await p.controller.stop() }
    }
}

/// Namespace for zoom navigation transitions, shared by a tab's stack.
private struct ZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var zoomNamespace: Namespace.ID? {
        get { self[ZoomNamespaceKey.self] }
        set { self[ZoomNamespaceKey.self] = newValue }
    }
}

extension View {
    /// Marks a card as the source of a zoom transition.
    @ViewBuilder
    func zoomSource(_ id: String, _ ns: Namespace.ID?) -> some View {
        if let ns { self.matchedTransitionSource(id: id, in: ns) } else { self }
    }

    /// Zooms the destination out of its source card.
    @ViewBuilder
    func zoomDestination(_ id: String, _ ns: Namespace.ID?) -> some View {
        if let ns { self.navigationTransition(.zoom(sourceID: id, in: ns)) } else { self }
    }
}
