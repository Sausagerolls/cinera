import Foundation
import Observation

/// Cinera's live connection to the server (its WebSocket). Lets the server
/// reach this device: SyncPlay commands, "stop, it's moved to another
/// device" when playback is handed off, and messages. Kept open while
/// signed in and online; reconnects on its own.
@MainActor
@Observable
public final class ServerConnection {
    public static let shared = ServerConnection()

    public private(set) var isConnected = false

    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var keepAlive: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var retryDelay: TimeInterval = 2

    private init() {}

    /// Opens the connection if it isn't already (safe to call often).
    public func start() {
        guard socket == nil, retry == nil else { return }
        Task { try? await connect() }
    }

    public func stop() {
        retry?.cancel()
        retry = nil
        keepAlive?.cancel()
        keepAlive = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        ready = false
        isConnected = false
    }

    func connect() async throws {
        if socket != nil { return }
        guard let client = Session.shared.client, !Connectivity.shared.isOffline,
              let req = client.socketRequest else { throw JellyfinError.message("Not connected.") }
        await client.sessionCapabilities()
        let task = URLSession.shared.webSocketTask(with: req)
        socket = task
        ready = false
        task.resume()
        receive(task)
        // Wait for the server's first message, so nothing sent straight
        // after (e.g. joining a SyncPlay group) is missed.
        for _ in 0..<30 where !ready { try? await Task.sleep(for: .milliseconds(100)) }
        isConnected = ready
        DebugLog.write("[Socket] \(ready ? "open" : "open, no greeting yet")")
    }

    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.socket === task else { return }
                switch result {
                case .success(let message):
                    switch message {
                    case .string(let text): self.handle(text)
                    case .data(let d): if let text = String(data: d, encoding: .utf8) { self.handle(text) }
                    @unknown default: break
                    }
                    self.receive(task)
                case .failure(let e):
                    DebugLog.write("[Socket] closed: \(e.localizedDescription)")
                    self.socket = nil
                    self.isConnected = false
                    self.keepAlive?.cancel()
                    self.scheduleReconnect()
                }
            }
        }
    }

    private func scheduleReconnect() {
        guard retry == nil, Session.shared.client != nil else { return }
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, 60)
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.retry = nil
            guard !Connectivity.shared.isOffline else { return }
            try? await self.connect()
        }
    }

    func send(_ obj: [String: Any]) {
        guard let socket, let data = try? JSONSerialization.data(withJSONObject: obj),
              let text = String(data: data, encoding: .utf8) else { return }
        socket.send(.string(text)) { _ in }
    }

    private func handle(_ text: String) {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let type = obj["MessageType"] as? String else { return }
        if !ready { ready = true; isConnected = true; retryDelay = 2 }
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
        case "SyncPlayCommand", "SyncPlayGroupUpdate":
            SyncPlayManager.shared.handleSocket(type: type, obj: obj)
        case "Playstate", "GeneralCommand":
            PlaybackHandoff.shared.handleSocket(type: type, obj: obj)
        case "LibraryChanged":
            // New items on the server: sync rules may want them.
            let data = obj["Data"] as? [String: Any]
            let added = (data?["ItemsAdded"] as? [Any])?.count ?? 0
            LibraryStore.shared.noteLibraryChanged()
            if added > 0 { DownloadManager.shared.applyRulesSoon(reason: "\(added) items added on server") }
        default:
            break
        }
    }
}
