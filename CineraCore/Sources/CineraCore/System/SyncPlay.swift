import Foundation
import Observation

/// SyncPlay: Jellyfin's own "watch together", across any Jellyfin apps on
/// the same server (web, Android, TV…), unlike SharePlay which is Apple-only.
///
/// The server runs the group: a member asks it to play, pause or seek, and
/// it tells every member (this app included) to do so at a set moment.
/// Commands arrive over the server's WebSocket; Cinera keeps its clock in
/// step with the server's so everyone acts at the same instant.
@MainActor
@Observable
public final class SyncPlayManager {
    public static let shared = SyncPlayManager()

    public private(set) var groups: [SyncPlayGroup] = []
    /// The group this device is in.
    public private(set) var group: SyncPlayGroup?
    /// Waiting, Paused, Playing or Buffering, as the server reports it.
    public private(set) var groupState: String?
    /// "Sam joined" style notes, newest last.
    public private(set) var notices: [String] = []
    public private(set) var error: String?
    public var isActive: Bool { group != nil }

    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    /// The server has spoken on the socket (it's registered for messages).
    @ObservationIgnored private var socketReady = false
    @ObservationIgnored private var keepAlive: Task<Void, Never>?
    @ObservationIgnored private weak var player: PlayerController?
    @ObservationIgnored private var watcher: Task<Void, Never>?
    /// Server clock minus ours, in seconds.
    @ObservationIgnored private var clockOffset: TimeInterval = 0
    @ObservationIgnored private var playlistItemId: String?
    @ObservationIgnored private var queueItemId: String?
    /// Set while carrying out the server's command, so the player's own
    /// play/pause/seek don't bounce back to the server as requests.
    @ObservationIgnored private var applying = false
    @ObservationIgnored private var reportedBuffering = false
    /// Last Unpause: where playback should be at a given server time.
    @ObservationIgnored private var anchor: (position: TimeInterval, serverTime: Date)?

    private init() {}

    // MARK: Groups

    public func refreshGroups() async {
        guard let client = Session.shared.client else { return }
        do { groups = try await client.syncPlayGroups(); error = nil }
        catch JellyfinError.http(let code) where code == 403 { groups = []; error = "Your Jellyfin account isn't allowed to use SyncPlay." }
        catch { self.error = error.localizedDescription }
    }

    /// Starts a group and joins it. Whatever's playing becomes the group's.
    public func create(name: String) async throws {
        try await connect()
        try await request("New", ["GroupName": name])
        log("created \(name)")
        await confirmGroup { $0.groupName == name }
        if let p = player { await share(p) }
    }

    public func join(_ g: SyncPlayGroup) async throws {
        try await connect()
        try await request("Join", ["GroupId": g.groupId])
        log("joining \(g.groupName ?? g.groupId)")
        await confirmGroup { $0.groupId == g.groupId }
    }

    /// In case the "joined" message was missed: look the group up.
    private func confirmGroup(_ match: (SyncPlayGroup) -> Bool) async {
        for _ in 0..<6 where group == nil {
            try? await Task.sleep(for: .milliseconds(500))
        }
        guard group == nil else { return }
        await refreshGroups()
        if let g = groups.first(where: match) {
            group = g
            groupState = g.state
            log("found group \(g.groupName ?? g.groupId) from list")
            if let p = player { watch(p) }
        }
    }

    public func leave() async {
        try? await request("Leave")
        left()
    }

    private func left() {
        group = nil
        groupState = nil
        playlistItemId = nil
        queueItemId = nil
        anchor = nil
        watcher?.cancel()
        disconnect()
    }

    // MARK: Player hooks

    /// The player started a title. In a group, the title is shared with it
    /// (unless the group asked for this title in the first place).
    func playerStarted(_ p: PlayerController) {
        player = p
        guard isActive else { return }
        watch(p)
        if p.item.id != queueItemId { Task { await share(p) } }
    }

    func playerStopped(_ p: PlayerController) {
        guard player === p else { return }
        player = nil
        watcher?.cancel()
    }

    /// The user pressed play or pause, or seeked. In a group, ask the server
    /// instead of acting; it replies with a command for everyone.
    /// Returns true when the request went to the group.
    func intercept(play: Bool?, seek: TimeInterval?, from p: PlayerController) -> Bool {
        guard isActive, !applying, player === p, p.item.id == queueItemId else { return false }
        Task {
            if let seek { try? await request("Seek", ["PositionTicks": seek.ticks]) }
            else if play == true { try? await request("Unpause") }
            else if play == false { try? await request("Pause") }
        }
        return true
    }

    private func share(_ p: PlayerController) async {
        queueItemId = p.item.id
        try? await request("SetNewQueue", ["PlayingQueue": [p.item.id], "PlayingItemPosition": 0,
                                           "StartPositionTicks": p.currentTime.ticks])
    }

    /// Reports buffering and readiness so the group waits for slow members,
    /// and nudges playback back in step if it drifts.
    private func watch(_ p: PlayerController) {
        watcher?.cancel()
        reportedBuffering = false
        watcher = Task { [weak self] in
            var wasBuffering: Bool?
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, let player = self.player, self.isActive, player.item.id == self.queueItemId else { continue }
                let buffering = player.isBuffering
                if buffering != wasBuffering {
                    wasBuffering = buffering
                    await self.report(buffering: buffering, player)
                }
                self.correctDrift(player)
            }
        }
    }

    private func report(buffering: Bool, _ p: PlayerController) async {
        guard let pid = playlistItemId else { return }
        let body: [String: Any] = ["When": Self.iso(serverNow), "PositionTicks": p.currentTime.ticks,
                                   "IsPlaying": p.isPlaying, "PlaylistItemId": pid]
        try? await request(buffering ? "Buffering" : "Ready", body)
    }

    private func correctDrift(_ p: PlayerController) {
        guard let anchor, p.isPlaying, !p.isBuffering, groupState == "Playing" else { return }
        let expected = anchor.position + serverNow.timeIntervalSince(anchor.serverTime) * Double(p.rate)
        if abs(p.currentTime - expected) > 1.5 {
            log("drift \(String(format: "%.1f", p.currentTime - expected))s, correcting")
            apply { p.seek(to: expected) }
        }
    }

    #if DEBUG
    /// Test hook: press pause as the user would.
    public func debugPressPause() {
        log("test: pressing pause")
        player?.pause()
    }
    #endif

    // MARK: Connection

    private func connect() async throws {
        guard socket == nil else { return }
        guard let client = Session.shared.client, let socketRequest = client.socketRequest else { throw JellyfinError.message("Not connected.") }
        await client.sessionCapabilities()
        await syncClock(client)
        let task = URLSession.shared.webSocketTask(with: socketRequest)
        socket = task
        socketReady = false
        task.resume()
        receive(task)
        // Wait for the server's first message, so group messages aren't lost.
        for _ in 0..<30 where !socketReady { try? await Task.sleep(for: .milliseconds(100)) }
        log(socketReady ? "socket open" : "socket open (no greeting yet)")
    }

    private func disconnect() {
        keepAlive?.cancel()
        keepAlive = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        socketReady = false
    }

    /// NTP-style offset from a few round trips; the quickest is most accurate.
    private func syncClock(_ client: JellyfinClient) async {
        var best: (offset: TimeInterval, delay: TimeInterval)?
        for _ in 0..<4 {
            let t0 = Date()
            guard let (t1, t2) = try? await client.serverTime() else { continue }
            let t3 = Date()
            let delay = t3.timeIntervalSince(t0) - t2.timeIntervalSince(t1)
            let offset = (t1.timeIntervalSince(t0) + t2.timeIntervalSince(t3)) / 2
            if best == nil || delay < best!.delay { best = (offset, delay) }
        }
        if let best {
            clockOffset = best.offset
            log(String(format: "clock offset %.3fs (round trip %.0f ms)", best.offset, best.delay * 1000))
            try? await request("Ping", ["Ping": Int(best.delay * 1000)])
        }
    }

    private var serverNow: Date { Date().addingTimeInterval(clockOffset) }

    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.socket === task else { return }
                switch result {
                case .success(let message):
                    if case .string(let text) = message { self.handle(text) }
                    else if case .data(let d) = message, let text = String(data: d, encoding: .utf8) { self.handle(text) }
                    self.receive(task)
                case .failure(let e):
                    self.log("socket closed: \(e.localizedDescription)")
                    self.socket = nil
                    if self.isActive {
                        // Reconnect and carry on in the group.
                        try? await Task.sleep(for: .seconds(2))
                        try? await self.connect()
                    }
                }
            }
        }
    }

    private func send(_ obj: [String: Any]) {
        guard let socket, let data = try? JSONSerialization.data(withJSONObject: obj),
              let text = String(data: data, encoding: .utf8) else { return }
        socket.send(.string(text)) { _ in }
    }

    // MARK: Messages

    private func handle(_ text: String) {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let type = obj["MessageType"] as? String else { return }
        socketReady = true
        switch type {
        case "ForceKeepAlive":
            let seconds = (obj["Data"] as? Double) ?? 60
            keepAlive?.cancel()
            keepAlive = Task { [weak self] in
                while !Task.isCancelled {
                    self?.send(["MessageType": "KeepAlive"])
                    try? await Task.sleep(for: .seconds(max(seconds / 2, 5)))
                }
            }
        case "SyncPlayCommand":
            if let data = obj["Data"] as? [String: Any] { command(data) }
        case "SyncPlayGroupUpdate":
            if let data = obj["Data"] as? [String: Any] { update(data) }
        default:
            break
        }
    }

    private func update(_ u: [String: Any]) {
        let type = u["Type"] as? String ?? ""
        let data = u["Data"]
        log("update \(type)")
        switch type {
        case "GroupJoined":
            if let d = data as? [String: Any], let g: SyncPlayGroup = Self.decode(d) {
                group = g
                groupState = g.state
                note("Joined \(g.groupName ?? "the group")")
                if let p = player { watch(p) }
            }
        case "UserJoined":
            if let n = data as? String, var g = group {
                g.participants = (g.participants ?? []) + [n]
                group = g
            }
            note("\(data as? String ?? "Someone") joined")
        case "UserLeft":
            if let n = data as? String, var g = group, let i = g.participants?.firstIndex(of: n) {
                g.participants?.remove(at: i)
                group = g
            }
            note("\(data as? String ?? "Someone") left")
        case "GroupLeft", "NotInGroup", "GroupDoesNotExist":
            note("Left the group")
            left()
        case "LibraryAccessDenied": note("Someone in the group can't access this title")
        case "CreateGroupDenied", "JoinGroupDenied":
            error = "Your Jellyfin account isn't allowed to use SyncPlay."
            left()
        case "StateUpdate":
            if let d = data as? [String: Any] { groupState = d["State"] as? String }
        case "PlayQueue":
            if let d = data as? [String: Any] { playQueue(d) }
        default:
            break
        }
    }

    /// The group's play queue changed: play what it says.
    private func playQueue(_ d: [String: Any]) {
        guard let list = d["Playlist"] as? [[String: Any]], !list.isEmpty else { return }
        let index = min(max(d["PlayingItemIndex"] as? Int ?? 0, 0), list.count - 1)
        guard let itemId = list[index]["ItemId"] as? String else { return }
        playlistItemId = list[index]["PlaylistItemId"] as? String
        let start = TimeInterval((d["StartPositionTicks"] as? Int64) ?? Int64(d["StartPositionTicks"] as? Int ?? 0)) / 10_000_000
        queueItemId = itemId
        if let p = player, p.item.id == itemId {
            watch(p)
            Task { await report(buffering: p.isBuffering, p) }
            return
        }
        log("opening \(itemId) at \(Int(start))s")
        Task { await DeepLink.shared.play(id: itemId, start: start) }
    }

    private func command(_ c: [String: Any]) {
        guard let name = c["Command"] as? String else { return }
        let positionTicks = (c["PositionTicks"] as? Int64) ?? Int64(c["PositionTicks"] as? Int ?? 0)
        let position = TimeInterval(positionTicks) / 10_000_000
        let when = (c["When"] as? String).flatMap(Self.parseDate) ?? serverNow
        let delay = max(when.timeIntervalSince(serverNow), 0)
        log("command \(name) at \(Int(position))s in \(String(format: "%.2f", delay))s")
        Task {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard let p = self.player else { return }
            switch name {
            case "Unpause":
                // Started a moment ago on the server's clock: catch up.
                let target = position + max(serverNow.timeIntervalSince(when), 0)
                anchor = (position, when)
                apply {
                    if abs(p.currentTime - target) > 0.5 { p.seek(to: target) }
                    p.play()
                }
            case "Pause":
                anchor = nil
                apply {
                    p.pause()
                    if abs(p.currentTime - position) > 0.5 { p.seek(to: position) }
                }
            case "Seek":
                anchor = nil
                apply {
                    p.pause()
                    p.seek(to: position)
                }
                // Tell the group once the new spot has loaded.
                try? await Task.sleep(for: .milliseconds(800))
                await report(buffering: p.isBuffering, p)
            case "Stop":
                anchor = nil
                apply { p.pause() }
            default:
                break
            }
            try? await Task.sleep(for: .milliseconds(600))
            log("player now \(p.isPlaying ? "playing" : "paused") at \(Int(p.currentTime))s")
        }
    }

    private func apply(_ body: () -> Void) {
        applying = true
        body()
        applying = false
    }

    private func request(_ action: String, _ body: [String: Any] = [:]) async throws {
        guard let client = Session.shared.client else { throw JellyfinError.message("Not connected.") }
        try await client.syncPlay(action, body)
    }

    private func note(_ s: String) {
        notices.append(s)
        if notices.count > 20 { notices.removeFirst(notices.count - 20) }
        log(s)
    }

    private func log(_ s: String) { DebugLog.write("[SyncPlay] \(s)") }

    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: d)
    }

    static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        // The server sends 7 decimal places; ISO8601DateFormatter takes 3.
        var t = s
        if let dot = t.firstIndex(of: "."), let end = t[dot...].firstIndex(where: { !$0.isNumber && $0 != "." }) {
            let digits = t[t.index(after: dot)..<end]
            if digits.count > 3 { t.replaceSubrange(t.index(after: dot)..<end, with: digits.prefix(3)) }
        }
        return f.date(from: t) ?? ISO8601DateFormatter().date(from: s)
    }

    static func decode<T: Decodable>(_ obj: [String: Any]) -> T? {
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
        return try? JellyfinCoding.decoder.decode(T.self, from: data)
    }
}
