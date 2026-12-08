#if os(macOS)
import Foundation
import Network
import Observation

/// Mac side of download sharing: a small HTTP/1.1 server on the local network.
///
/// Routes (all need the shared key, see `MediaShare`):
/// - `GET /v1/library`             downloaded titles as JSON
/// - `GET /v1/file/{id}`           a title's video, with byte ranges for seeking
/// - `GET /v1/art/{id}/{type}`     artwork (title or series)
/// - `GET /v1/sub/{id}/{index}`    a downloaded subtitle file
@MainActor
@Observable
public final class ShareServer {
    public static let shared = ShareServer()

    public private(set) var isRunning = false
    /// Devices that made a request in the last minute.
    public private(set) var recentClients = 0
    public private(set) var lastError: String?
    public private(set) var port: UInt16?

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var connections: [ObjectIdentifier: ShareHTTPConnection] = [:]
    @ObservationIgnored private var clientSeen: [String: Date] = [:]
    @ObservationIgnored private let queue = DispatchQueue(label: "com.giantmushroom.cinera.share")
    @ObservationIgnored private var wanted = false
    @ObservationIgnored private var watcher: Task<Void, Never>?

    private init() {}

    public var enabled: Bool {
        get { UserDefaults.standard.object(forKey: MediaShare.enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: MediaShare.enabledKey); refresh() }
    }

    /// Runs the server whenever the user is Pro and sharing is on.
    public func startAutomatically() {
        guard watcher == nil else { return }
        refresh()
        // Pro state can change after launch (purchase, restore, refund).
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                self?.refresh()
            }
        }
    }

    public func refresh() {
        update(enabled: ProStore.shared.isPro && enabled)
    }

    private func update(enabled want: Bool) {
        wanted = want
        if want, listener == nil { start() } else if !want, listener != nil { stop() }
    }

    private func start() {
        DebugLog.write("[Share] starting server")
        let key = MediaShare.ensureKey()
        do {
            let params = NWParameters.tcp
            params.includePeerToPeer = false
            let l = try NWListener(using: params)
            l.service = NWListener.Service(name: Host.current().localizedName ?? "Mac", type: MediaShare.serviceType)
            l.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.lastError = nil
                        self.port = l.port?.rawValue
                        DebugLog.write("[Share] server ready on port \(l.port?.rawValue ?? 0)")
                    case .failed(let e):
                        self.isRunning = false
                        self.lastError = "\(e)".contains("65555")
                            ? "Allow Cinera to use the local network in System Settings › Privacy & Security › Local Network."
                            : e.localizedDescription
                        DebugLog.write("[Share] server failed: \(e)")
                        self.stop()
                        try? await Task.sleep(for: .seconds(5))
                        if self.wanted, self.listener == nil { self.start() }
                    case .cancelled:
                        self.isRunning = false
                    default: break
                    }
                }
            }
            l.newConnectionHandler = { [weak self] nw in
                Task { @MainActor in self?.accept(nw, key: key) }
            }
            l.start(queue: queue)
            listener = l
        } catch {
            lastError = error.localizedDescription
            DebugLog.write("[Share] could not start: \(error)")
        }
    }

    private func stop() {
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.cancel() }
        connections.removeAll()
        isRunning = false
    }

    private func accept(_ nw: NWConnection, key: String) {
        let conn = ShareHTTPConnection(nw, queue: queue, key: key, handler: { [weak self] req in
            await self?.handle(req) ?? .status(500)
        }, onClose: { [weak self] c in
            Task { @MainActor in self?.connections.removeValue(forKey: ObjectIdentifier(c)) }
        })
        connections[ObjectIdentifier(conn)] = conn
        conn.start()
    }

    private func noteClient(_ host: String) {
        let now = Date()
        clientSeen[host] = now
        clientSeen = clientSeen.filter { now.timeIntervalSince($0.value) < 60 }
        if recentClients != clientSeen.count { recentClients = clientSeen.count }
    }

    // MARK: Routes

    fileprivate func handle(_ req: ShareRequest) async -> ShareResponse {
        noteClient(req.peer)
        let parts = req.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, "/" + parts[0] == MediaShare.apiPrefix else { return .status(404) }
        if parts[1] == "watch", req.method == "POST" { return await watchSync(req.body, from: req.peer) }
        guard req.method == "GET" else { return .status(404) }
        let dm = DownloadManager.shared
        switch (parts[1], parts.count) {
        case ("library", 2):
            guard let data = try? JellyfinCoding.encoder.encode(dm.shareSnapshot()) else { return .status(500) }
            return .data(data, type: "application/json")
        case ("file", 3):
            guard let url = dm.localFile(for: parts[2]) else { return .status(404) }
            return .file(url, type: Self.mimeType(url.pathExtension))
        case ("art", 4):
            guard let type = ImageType(rawValue: parts[3]), let url = dm.localArtwork(for: parts[2], type: type),
                  FileManager.default.fileExists(atPath: url.path) else { return .status(404) }
            return .file(url, type: "image/jpeg")
        case ("sub", 4):
            guard let index = Int(parts[3]),
                  let sub = dm.record(for: parts[2])?.subtitles.first(where: { $0.streamIndex == index }) else { return .status(404) }
            return dm.subtitleFile(for: parts[2], index: index).map { .file($0, type: "text/vtt") } ?? .status(404)
        default:
            return .status(404)
        }
    }

    /// The other device sends its recent watch history; the newest of each
    /// title is kept on both sides (only for the same Jellyfin user).
    private func watchSync(_ body: Data, from peer: String) async -> ShareResponse {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        guard let theirs = try? d.decode(WatchSyncPayload.self, from: body) else { return .status(400) }
        guard let me = Session.shared.current, me.userId == theirs.userId else { return .status(409) }
        await WatchLedger.shared.merge(theirs.entries, from: "device at \(peer)")
        let mine = WatchSyncPayload(userId: me.userId, serverId: me.serverId, entries: WatchLedger.shared.recent())
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        guard let data = try? e.encode(mine) else { return .status(500) }
        return .data(data, type: "application/json")
    }

    static func mimeType(_ ext: String) -> String {
        switch ext.lowercased() {
        case "mp4", "m4v": return "video/mp4"
        case "mov": return "video/quicktime"
        case "mkv": return "video/x-matroska"
        case "webm": return "video/webm"
        case "avi": return "video/x-msvideo"
        case "ts", "m2ts": return "video/mp2t"
        default: return "application/octet-stream"
        }
    }
}

struct ShareRequest: Sendable {
    let method: String
    let path: String
    let query: [String: String]
    let headers: [String: String]
    let peer: String
    var body = Data()
}

enum ShareResponse: Sendable {
    case status(Int)
    case data(Data, type: String)
    case file(URL, type: String)
}

/// One keep-alive HTTP/1.1 connection. Requests are handled one at a time.
final class ShareHTTPConnection: @unchecked Sendable {
    private let nw: NWConnection
    private let queue: DispatchQueue
    private let key: String
    private let handler: @Sendable (ShareRequest) async -> ShareResponse
    private let onClose: @Sendable (ShareHTTPConnection) -> Void
    private var buffer = Data()
    private var closed = false

    private static let maxHeader = 64 * 1024
    private static let chunk = 512 * 1024

    init(_ nw: NWConnection, queue: DispatchQueue, key: String,
         handler: @escaping @Sendable (ShareRequest) async -> ShareResponse,
         onClose: @escaping @Sendable (ShareHTTPConnection) -> Void) {
        self.nw = nw; self.queue = queue; self.key = key
        self.handler = handler; self.onClose = onClose
    }

    func start() {
        nw.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        nw.start(queue: queue)
        readHeader()
    }

    func cancel() { nw.cancel() }

    private func close() {
        guard !closed else { return }
        closed = true
        nw.cancel()
        onClose(self)
    }

    private var peer: String {
        if case .hostPort(let host, _) = nw.endpoint { return "\(host)" }
        return "?"
    }

    private func readHeader() {
        if let r = buffer.range(of: Data("\r\n\r\n".utf8)) {
            let head = buffer.subdata(in: buffer.startIndex..<r.lowerBound)
            buffer.removeSubrange(buffer.startIndex..<r.upperBound)
            parse(head)
            return
        }
        guard buffer.count < Self.maxHeader else { return respond(.status(431), keepAlive: false) }
        nw.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, done, error in
            guard let self else { return }
            if let data { self.buffer.append(data) }
            if error != nil || (done && (data?.isEmpty ?? true)) { return self.close() }
            self.readHeader()
        }
    }

    private func parse(_ head: Data) {
        guard let text = String(data: head, encoding: .utf8) else { return respond(.status(400), keepAlive: false) }
        let lines = text.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else { return respond(.status(400), keepAlive: false) }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let c = line.firstIndex(of: ":") else { continue }
            headers[line[..<c].trimmingCharacters(in: .whitespaces).lowercased()] =
                line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
        }
        let method = String(first[0])
        let comps = URLComponents(string: String(first[1]))
        var query: [String: String] = [:]
        for q in comps?.queryItems ?? [] { query[q.name] = q.value ?? "" }
        let path = comps?.percentEncodedPath.removingPercentEncoding ?? "/"
        let keepAlive = headers["connection"]?.lowercased() != "close"

        let given = headers[MediaShare.keyHeader.lowercased()] ?? query["key"] ?? ""
        guard MediaShare.keysMatch(given, key) || MediaShare.matchesPairingCode(given) else {
            DebugLog.write("[Share] refused \(method) \(path) from \(peer): bad key")
            return respond(.status(401), keepAlive: false)
        }
        let range = headers["range"]
        var req = ShareRequest(method: method, path: path, query: query, headers: headers, peer: peer)
        let length = Int(headers["content-length"] ?? "") ?? 0
        guard length <= 4_000_000 else { return respond(.status(413), keepAlive: false) }
        readBody(length) { [weak self] body in
            guard let self else { return }
            req.body = body
            let r = req
            Task {
                let res = await self.handler(r)
                self.queue.async { self.respond(res, range: range, keepAlive: keepAlive) }
            }
        }
    }

    /// Reads a request body of `length` bytes (part may already be buffered).
    private func readBody(_ length: Int, done: @escaping (Data) -> Void) {
        if buffer.count >= length {
            let body = Data(buffer.prefix(length))
            buffer.removeFirst(length)
            return done(body)
        }
        nw.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, finished, error in
            guard let self else { return }
            if let data { self.buffer.append(data) }
            if error != nil || (finished && (data?.isEmpty ?? true)) { return self.close() }
            self.readBody(length, done: done)
        }
    }

    private func respond(_ res: ShareResponse, range: String? = nil, keepAlive: Bool) {
        switch res {
        case .status(let code):
            sendHead(code, ["Content-Length": "0"], keepAlive: keepAlive) { self.finish(keepAlive) }
        case .data(let data, let type):
            sendHead(200, ["Content-Type": type, "Content-Length": "\(data.count)"], keepAlive: keepAlive) {
                self.nw.send(content: data, completion: .contentProcessed { _ in self.finish(keepAlive) })
            }
        case .file(let url, let type):
            sendFile(url, type: type, range: range, keepAlive: keepAlive)
        }
    }

    private func sendFile(_ url: URL, type: String, range: String?, keepAlive: Bool) {
        guard let fh = try? FileHandle(forReadingFrom: url),
              let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
        else { return respond(.status(404), keepAlive: keepAlive) }
        var start: Int64 = 0, end: Int64 = size - 1, code = 200
        var headers = ["Content-Type": type, "Accept-Ranges": "bytes"]
        if let range, range.hasPrefix("bytes="), size > 0 {
            let spec = range.dropFirst(6).split(separator: ",")[0].split(separator: "-", omittingEmptySubsequences: false)
            if spec.count == 2 {
                if spec[0].isEmpty, let n = Int64(spec[1]) {
                    start = max(0, size - n)
                } else if let a = Int64(spec[0]) {
                    start = a
                    if let b = Int64(spec[1]) { end = min(b, size - 1) }
                }
            }
            guard start <= end, start < size else {
                try? fh.close()
                return sendHead(416, ["Content-Range": "bytes */\(size)", "Content-Length": "0"], keepAlive: keepAlive) { self.finish(keepAlive) }
            }
            code = 206
            headers["Content-Range"] = "bytes \(start)-\(end)/\(size)"
        }
        let total = size == 0 ? 0 : end - start + 1
        headers["Content-Length"] = "\(total)"
        try? fh.seek(toOffset: UInt64(start))
        var remaining = total
        sendHead(code, headers, keepAlive: keepAlive) {
            func next() {
                guard remaining > 0, !self.closed else { try? fh.close(); return self.finish(keepAlive) }
                let data = fh.readData(ofLength: Int(min(Int64(Self.chunk), remaining)))
                guard !data.isEmpty else { try? fh.close(); return self.close() }
                remaining -= Int64(data.count)
                self.nw.send(content: data, completion: .contentProcessed { error in
                    if error != nil { try? fh.close(); return self.close() }
                    next()
                })
            }
            next()
        }
    }

    private func sendHead(_ code: Int, _ headers: [String: String], keepAlive: Bool, then: @escaping () -> Void) {
        var head = "HTTP/1.1 \(code) \(HTTPURLResponse.localizedString(forStatusCode: code).capitalized)\r\n"
        for (k, v) in headers { head += "\(k): \(v)\r\n" }
        head += "Connection: \(keepAlive ? "keep-alive" : "close")\r\n\r\n"
        nw.send(content: Data(head.utf8), completion: .contentProcessed { error in
            if error != nil { return self.close() }
            then()
        })
    }

    private func finish(_ keepAlive: Bool) {
        if keepAlive, !closed { readHeader() } else { close() }
    }
}
#endif
