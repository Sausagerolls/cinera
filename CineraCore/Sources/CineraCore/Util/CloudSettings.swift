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
        // A fresh install adopts what's in iCloud; otherwise local wins.
        if defaults.object(forKey: "cinera.cloudSettingsSeeded") == nil {
            defaults.set(true, forKey: "cinera.cloudSettingsSeeded")
            pull(nil)
        }
        schedulePush()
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

    private func push() {
        var changed = false
        for k in Self.keys {
            let local = defaults.object(forKey: k)
            let remote = kvs.object(forKey: k)
            if let local, !(local as AnyObject).isEqual(remote) {
                kvs.set(local, forKey: k)
                changed = true
            }
        }
        if changed { kvs.synchronize() }
    }

    private func pull(_ keys: [String]?) {
        guard Self.isEnabled else { return }
        applying = true
        defer { applying = false }
        for k in keys ?? Self.keys where Self.keys.contains(k) {
            if let v = kvs.object(forKey: k) { defaults.set(v, forKey: k) }
        }
        HomeLayout.shared.reload()
        PlaybackSettings.shared.reload()
        LibraryVisibility.shared.reload()
        Theme.shared.reload()
        if let q = DownloadQuality(rawValue: defaults.integer(forKey: "dl.quality")), q != DownloadManager.shared.defaultQuality {
            DownloadManager.shared.defaultQuality = q
        }
    }
}
