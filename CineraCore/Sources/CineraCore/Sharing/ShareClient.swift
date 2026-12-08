#if os(iOS)
import Foundation
import Network
import Observation

/// iPhone/iPad side of download sharing: finds a Mac sharing its downloads,
/// loads that list, and gives the player URLs to stream from it. Works with
/// no Jellyfin server at all (Offline Mode included).
@MainActor
@Observable
public final class ShareClient {
    public static let shared = ShareClient()

    public enum State: Equatable {
        case idle
        case searching
        /// A Mac is sharing but this device doesn't have the iCloud key yet.
        case needsKey(name: String)
        case connected(name: String)
        case failed(String)
    }

    public private(set) var state: State = .idle
    public private(set) var library: MediaShare.Library? {
        didSet { titles = Dictionary((library?.titles ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
    }
    /// Titles by id, for fast lookups.
    public private(set) var titles: [String: MediaShare.Title] = [:]

    @ObservationIgnored private var base: URL?
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var resolver: NWConnection?
    @ObservationIgnored private var resolvingName: String?
    @ObservationIgnored private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    private init() {
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, case .needsKey = self.state else { return }
                Task { await self.loadLibrary() }
            }
        }
    }

    public var isConnected: Bool { if case .connected = state { return true } else { return false } }
    public var macName: String? {
        switch state {
        case .connected(let n), .needsKey(let n): return n
        default: return nil
        }
    }

    // MARK: Discovery

    /// Look for a Mac (app active and Pro).
    public func start() {
        guard browser == nil, ProStore.shared.isPro else { return }
        if state == .idle { state = .searching }
        let b = NWBrowser(for: .bonjour(type: MediaShare.serviceType, domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in self?.resultsChanged(results) }
        }
        b.stateUpdateHandler = { [weak self] st in
            if case .failed(let e) = st {
                Task { @MainActor in
                    DebugLog.write("[Share] browse failed: \(e)")
                    self?.state = .failed(e.localizedDescription)
                    self?.browser?.cancel()
                    self?.browser = nil
                }
            }
        }
        b.start(queue: .main)
        browser = b
    }

    /// Stop looking. `forget` also drops the Mac.
    public func stop(forget: Bool = false) {
        browser?.cancel(); browser = nil
        resolver?.cancel(); resolver = nil
        guard forget else { return }
        base = nil
        resolvingName = nil
        library = nil
        state = .idle
    }

    public func refresh() async { await loadLibrary() }

    private func resultsChanged(_ results: Set<NWBrowser.Result>) {
        guard let result = results.first(where: { if case .service = $0.endpoint { return true } else { return false } }),
              case .service(let name, _, _, _) = result.endpoint else {
            base = nil; library = nil
            state = .searching
            return
        }
        guard name != resolvingName || base == nil else { return }
        resolve(result.endpoint, name: name)
    }

    private func resolve(_ endpoint: NWEndpoint, name: String) {
        resolver?.cancel()
        resolvingName = name
        let params = NWParameters.tcp
        if let ip = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        let c = NWConnection(to: endpoint, using: params)
        c.stateUpdateHandler = { [weak self] st in
            Task { @MainActor in
                guard let self else { return }
                switch st {
                case .ready:
                    if case .hostPort(let host, let port) = c.currentPath?.remoteEndpoint {
                        var h = "\(host)"
                        if let pct = h.firstIndex(of: "%") { h = String(h[..<pct]) }
                        if h.contains(":") { h = "[\(h)]" }
                        self.base = URL(string: "http://\(h):\(port.rawValue)")
                        DebugLog.write("[Share] found '\(name)'")
                        c.cancel()
                        await self.loadLibrary()
                    }
                case .failed(let e):
                    DebugLog.write("[Share] resolve failed: \(e)")
                    self.state = .failed(e.localizedDescription)
                default: break
                }
            }
        }
        c.start(queue: .main)
        resolver = c
    }

    private func loadLibrary() async {
        guard let base, let name = resolvingName else { return }
        guard let key = MediaShare.key else { state = .needsKey(name: name); return }
        var req = URLRequest(url: base.appendingPathComponent("v1/library"))
        req.setValue(key, forHTTPHeaderField: MediaShare.keyHeader)
        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 { state = .needsKey(name: name); return }
            guard code == 200 else { state = .failed("The Mac answered \(code)."); return }
            library = try JellyfinCoding.decoder.decode(MediaShare.Library.self, from: data)
            state = .connected(name: library?.name ?? name)
            startWatchSync()
            DebugLog.write("[Share] loaded \(library?.titles.count ?? 0) titles from '\(name)'")
        } catch {
            DebugLog.write("[Share] library load failed: \(error.localizedDescription)")
            state = .failed(error.localizedDescription)
        }
    }

    // MARK: Watch history

    @ObservationIgnored private var watchLoop: Task<Void, Never>?
    @ObservationIgnored private var watchSoon: Task<Void, Never>?

    /// Swaps watch history with the Mac now and every two minutes while connected.
    private func startWatchSync() {
        guard watchLoop == nil else { return }
        watchLoop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isConnected else { break }
                await self.syncWatch()
                try? await Task.sleep(for: .seconds(120))
            }
            self?.watchLoop = nil
        }
    }

    /// After playback stops: share it shortly (one sync for several changes).
    public func syncWatchSoon() {
        guard isConnected else { return }
        watchSoon?.cancel()
        watchSoon = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await self?.syncWatch()
        }
    }

    /// Sends this device's recent watch history to the Mac and takes back
    /// anything newer there. Only between devices with the same Jellyfin user.
    public func syncWatch() async {
        guard isConnected, let base, let key = MediaShare.key, let me = Session.shared.current else { return }
        let payload = WatchSyncPayload(userId: me.userId, serverId: me.serverId, entries: WatchLedger.shared.recent())
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        var req = URLRequest(url: base.appendingPathComponent("v1/watch"))
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: MediaShare.keyHeader)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? e.encode(payload)
        do {
            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 409 { DebugLog.write("[WatchSync] the Mac is signed in as a different user; not sharing"); return }
            guard code == 200 else { DebugLog.write("[WatchSync] Mac answered \(code)"); return }
            let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
            let theirs = try d.decode(WatchSyncPayload.self, from: data)
            guard theirs.userId == me.userId else { return }
            await WatchLedger.shared.merge(theirs.entries, from: macName ?? "the Mac")
        } catch {
            DebugLog.write("[WatchSync] failed: \(error.localizedDescription)")
        }
    }

    // MARK: URLs

    private func url(_ path: String) -> URL? {
        guard isConnected, let base, let key = MediaShare.key,
              var c = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false) else { return nil }
        c.queryItems = [URLQueryItem(name: "key", value: key)]
        return c.url
    }

    /// Stream URL for a title on the Mac (the key rides in the query so the
    /// player can use it directly).
    public func streamURL(for id: String) -> URL? {
        guard titles[id] != nil else { return nil }
        return url("v1/file/\(id)")
    }

    public func fileExtension(for id: String) -> String? { titles[id]?.fileExtension }

    public func artworkURL(for id: String, type: ImageType) -> URL? {
        if let t = titles[id], !t.artwork.contains(type.rawValue) { return nil }
        guard titles[id] != nil || library?.containers.contains(where: { $0.id == id }) == true else { return nil }
        return url("v1/art/\(id)/\(type.rawValue)")
    }

    public func subtitles(for id: String) -> [SubtitleOption] {
        (titles[id]?.subtitles ?? []).map {
            SubtitleOption(streamIndex: $0.streamIndex, label: $0.label, language: $0.language,
                           isForced: $0.isForced, isText: true, url: url("v1/sub/\(id)/\($0.streamIndex)"))
        }
    }
}
#endif
