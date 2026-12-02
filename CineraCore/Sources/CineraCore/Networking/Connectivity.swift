import Foundation
import Network
import Observation

/// Network path + server reachability. Drives offline mode and the
/// Wi-Fi vs cellular bitrate choice.
@MainActor
@Observable
public final class Connectivity {
    public static let shared = Connectivity()

    public private(set) var hasNetwork = true
    /// Cellular or personal hotspot.
    public private(set) var isExpensive = false
    /// Low Data Mode.
    public private(set) var isConstrained = false
    /// Last API call reached the server.
    public private(set) var serverReachable = true

    /// User-chosen Offline Mode: only downloads, no server traffic.
    public var offlineMode: Bool = UserDefaults.standard.bool(forKey: "cinera.offlineMode") {
        didSet {
            UserDefaults.standard.set(offlineMode, forKey: "cinera.offlineMode")
            if !offlineMode { recheck() }
            LibraryStore.shared.invalidateHome()
        }
    }

    /// Lost the server without the user asking (Offline Mode hides the notice).
    public var showsOfflineNotice: Bool { !offlineMode && (!hasNetwork || !serverReachable) }

    /// Show downloaded content only.
    public var isOffline: Bool { offlineMode || !hasNetwork || !serverReachable }

    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            Task { @MainActor in
                let shared = Connectivity.shared
                let wasOnline = shared.hasNetwork
                shared.hasNetwork = path.status == .satisfied
                shared.isExpensive = path.isExpensive
                shared.isConstrained = path.isConstrained
                if !wasOnline && shared.hasNetwork { shared.recheck() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "cinera.path"))
    }

    public func noteServerReachable() {
        if !serverReachable {
            serverReachable = true
            Task { await OfflineProgressQueue.shared.flush(); await SubtitleUploads.shared.flush() }
            ServerConnection.shared.start()
        }
    }

    public func noteServerUnreachable() { serverReachable = false }

    /// Pings the server; flips reachability either way.
    public func recheck() {
        guard let client = Session.shared.client else { return }
        Task {
            do {
                _ = try await client.publicInfo()
                noteServerReachable()
            } catch {
                noteServerUnreachable()
            }
        }
    }
}
