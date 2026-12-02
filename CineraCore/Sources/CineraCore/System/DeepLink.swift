import Foundation
import Observation
import CoreSpotlight
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// Routes Spotlight results, Shortcuts, `cinera://` URLs and SharePlay
/// invitations into the app. Root views watch `pendingOpen` / `pendingPlay`.
@MainActor
@Observable
public final class DeepLink {
    public static let shared = DeepLink()

    /// Show this item's detail page.
    public var pendingOpen: BaseItem?
    /// Start playing this item.
    public var pendingPlay: BaseItem?
    /// Where to start `pendingPlay` (nil = resume as usual).
    public var pendingPlayStart: TimeInterval?

    private init() {}

    public static func url(open id: String) -> URL { URL(string: "cinera://item/\(id)")! }
    public static func url(play id: String) -> URL { URL(string: "cinera://play/\(id)")! }

    /// Handles a `cinera://item/<id>` or `cinera://play/<id>` URL.
    @discardableResult
    public func handle(url: URL) -> Bool {
        guard url.scheme == "cinera", let id = url.pathComponents.dropFirst().first ?? Optional(url.lastPathComponent) else { return false }
        switch url.host {
        case "item": Task { await open(id: id) }
        case "play": Task { await play(id: id) }
        default: return false
        }
        return true
    }

    /// Handles a Spotlight tap.
    @discardableResult
    public func handle(activity: NSUserActivity) -> Bool {
        guard activity.activityType == CSSearchableItemActionType,
              let ident = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
              ident.hasPrefix(SpotlightIndex.prefix) else { return false }
        let id = String(ident.dropFirst(SpotlightIndex.prefix.count))
        Task { await open(id: id) }
        return true
    }

    public func open(id: String) async {
        if let item = await resolve(id) { pendingOpen = item }
    }

    public func play(id: String, start: TimeInterval? = nil) async {
        if let item = await resolve(id) { pendingPlayStart = start; pendingPlay = item }
    }

    public func play(_ item: BaseItem) { pendingPlayStart = nil; pendingPlay = item }

    /// Picks up a title playing on another of the user's devices (Handoff).
    @discardableResult
    public func handle(handoff activity: NSUserActivity) -> Bool {
        guard activity.activityType == Handoff.activityType,
              let info = activity.userInfo, let id = info["itemId"] as? String else { return false }
        DebugLog.write("[Handoff] received \(id)")
        let position = info["position"] as? Double
        // Same server and user as the other device: switch account if needed.
        let server = info["serverURL"] as? String, user = info["userId"] as? String
        let serverId = info["serverId"] as? String
        let session = Session.shared
        if let user, session.current?.userId != user || (session.current?.serverURL != server && session.current?.serverId != serverId),
           let match = session.accounts.first(where: { $0.userId == user && ($0.serverURL == server || ($0.serverId != nil && $0.serverId == serverId)) }) {
            session.switchTo(match)
        }
        let fromDevice = info["deviceId"] as? String
        Task {
            guard let item = await resolve(id) else { return }
            pendingPlayStart = position.map { max(0, $0 - 3) }   // a moment of overlap
            pendingPlay = item
            // Stop it on the device it came from.
            if let fromDevice { await PlaybackHandoff.shared.stopOtherDevice(deviceId: fromDevice, itemId: id) }
        }
        return true
    }

    private func resolve(_ id: String) async -> BaseItem? {
        if let client = Session.shared.client, !Connectivity.shared.isOffline, let item = try? await client.item(id) {
            return item
        }
        return DownloadManager.shared.record(for: id)?.item ?? DownloadManager.shared.containers[id]
    }
}

/// Puts films and shows the user sees into Spotlight.
public enum SpotlightIndex {
    static let prefix = "cinera.item."
    static let domain = "cinera.library"

    /// Settings switch: show Cinera titles in Spotlight (on by default).
    @MainActor public static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "spotlight.enabled") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "spotlight.enabled")
            if !newValue { clear() }
        }
    }

    @MainActor
    public static func index(_ items: [BaseItem]) {
        guard isEnabled else { return }
        let useful = items.filter { $0.isMovie || $0.isSeries || $0.isEpisode }
        guard !useful.isEmpty else { return }
        let entries: [(BaseItem, URL?)] = useful.map { ($0, $0.imageURL(.primary, width: 180)) }
        Task.detached(priority: .utility) {
            var searchable: [CSSearchableItem] = []
            for (item, art) in entries {
                let attrs = CSSearchableItemAttributeSet(contentType: .movie)
                attrs.title = item.isEpisode ? "\(item.seriesName ?? "") – \(item.displayName)" : item.displayName
                attrs.contentDescription = [Fmt.years(item), item.overview].compactMap { $0 }.joined(separator: " · ")
                attrs.keywords = (item.genres ?? []) + [item.seriesName, item.originalTitle].compactMap { $0 }
                if let art, let data = try? await URLSession.shared.data(from: art).0 { attrs.thumbnailData = data }
                searchable.append(CSSearchableItem(uniqueIdentifier: prefix + item.id, domainIdentifier: domain, attributeSet: attrs))
            }
            try? await CSSearchableIndex.default().indexSearchableItems(searchable)
        }
    }

    public static func clear() {
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in }
    }
}

/// Continue watching on another device.
public enum Handoff {
    /// Also listed under NSUserActivityTypes in both apps' Info.plist.
    public static let activityType = "com.giantmushroom.cinera.watching"

    static func userInfo(itemId: String, position: TimeInterval, account: Account) -> [String: Any] {
        var info: [String: Any] = ["itemId": itemId, "position": position,
                                   "serverURL": account.serverURL, "userId": account.userId,
                                   "deviceId": AppIdentity.deviceId]
        if let id = account.serverId { info["serverId"] = id }
        return info
    }
}
