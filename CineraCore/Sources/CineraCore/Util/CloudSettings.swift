import Foundation

/// Mirrors app settings to iCloud key-value storage so the home layout,
/// playback preferences, hidden libraries and accent follow the user to
/// every device.
@MainActor
public final class CloudSettings {
    public static let shared = CloudSettings()
    public static let enabledKey = "cinera.icloudSettings"

    static let keys = [
        "cinera.homeLayout", "cinera.hiddenLibraries", "cinera.accent",
        "pb.wifiBitrate", "pb.cellBitrate", "pb.codec", "pb.hdr", "pb.forceTranscode", "pb.autoNext",
        "pb.skipIntro", "pb.skipCredits", "pb.audioLang", "pb.subLang", "pb.subsOn", "pb.subScale",
        "pb.skipFwd", "pb.skipBack", "dl.quality",
        // Viewing and accessibility
        "display.hideSpoilers", "a11y.reduceMotion", "a11y.contrast", "a11y.sdh", "a11y.ad",
        "cinera.appearance", "cinera.colorVision",
        // Subtitle style and theme (Pro)
        "px.subFont", "px.subColour", "px.subBackdrop", "px.subPosition", "px.subBold", "px.trueBlack",
        "cinera.sidebarLayout",
    ]

    public static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    private let kvs = NSUbiquitousKeyValueStore.default
    private let defaults = UserDefaults.standard
    private var applying = false
    private var pushTask: Task<Void, Never>?
    private var started = false

    private init() {}

    public func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                               object: kvs, queue: .main) { [weak self] note in
            let changed = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            MainActor.assumeIsolated { self?.pull(changed) }
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                               object: defaults, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedulePush() }
        }
        kvs.synchronize()
        // Adopt what other devices changed, except settings changed here
        // since the last sync (those are sent instead).
        pull(Self.keys.filter { !changedHere($0) })
        schedulePush()
    }

    /// Values as of the last sync, to tell a change made on this device
    /// from one that came from another device.
    private var snapshot: [String: Any] {
        get { defaults.dictionary(forKey: "cinera.cloudSnapshot") ?? [:] }
        set { defaults.set(newValue, forKey: "cinera.cloudSnapshot") }
    }

    private func changedHere(_ key: String) -> Bool {
        let local = defaults.object(forKey: key)
        let synced = snapshot[key]
        if local == nil { return false }
        if synced == nil { return kvs.object(forKey: key) == nil }   // new here, nothing in iCloud yet
        return !(local as AnyObject).isEqual(synced)
    }

    private func schedulePush() {
        guard !applying, Self.isEnabled else { return }
        pushTask?.cancel()
        pushTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            push()
        }
    }

    /// Sends only settings changed on this device since the last sync, so
    /// launching a device never overwrites what another device changed.
    private func push() {
        var changed = false
        var snap = snapshot
        var updated = false
        for k in Self.keys where changedHere(k) {
            guard let local = defaults.object(forKey: k) else { continue }
            if !(local as AnyObject).isEqual(kvs.object(forKey: k)) {
                kvs.set(local, forKey: k)
                changed = true
            }
            snap[k] = local
            updated = true
        }
        // Only write when something moved, or the write itself would
        // trigger another push.
        if updated { snapshot = snap }
        if changed { kvs.synchronize() }
    }

    private func pull(_ keys: [String]?) {
        guard Self.isEnabled else { return }
        applying = true
        defer { applying = false }
        var snap = snapshot
        for k in keys ?? Self.keys where Self.keys.contains(k) {
            if let v = kvs.object(forKey: k) {
                defaults.set(v, forKey: k)
                snap[k] = v
            }
        }
        snapshot = snap
        HomeLayout.shared.reload()
        PlaybackSettings.shared.reload()
        LibraryVisibility.shared.reload()
        Theme.shared.reload()
        DisplayPreferences.shared.reload()
        SidebarLayout.shared.reload()
        PlayerPreferences.shared.reloadSynced()
        if let q = DownloadQuality(rawValue: defaults.integer(forKey: "dl.quality")), q != DownloadManager.shared.defaultQuality {
            DownloadManager.shared.defaultQuality = q
        }
    }
}
