import Foundation
import Observation

/// Server dashboard for administrators: who's watching, what's converting,
/// library scans, scheduled tasks and recent activity.
@MainActor
@Observable
public final class ServerAdmin {
    public static let shared = ServerAdmin()

    public private(set) var isAdmin = false
    public private(set) var info: ServerSystemInfo?
    public private(set) var sessions: [AdminSession] = []
    public private(set) var tasks: [ServerTask] = []
    public private(set) var activity: [ServerActivity] = []
    public var message: String?

    private init() {}

    public func checkAdmin() async {
        guard let client = Session.shared.client, !Connectivity.shared.isOffline else { return }
        isAdmin = (try? await client.isAdministrator()) ?? false
    }

    public func reset() {
        isAdmin = false; info = nil; sessions = []; tasks = []; activity = []
    }

    /// Everything; `light` = just sessions and tasks (for polling).
    public func load(light: Bool = false) async {
        guard isAdmin, let client = Session.shared.client, !Connectivity.shared.isOffline else { return }
        async let s = try? client.activeSessions()
        async let t = try? client.scheduledTasks()
        let (ss, tt) = await (s, t)
        if let ss { sessions = ss.sorted(by: Self.order) }
        if let tt { tasks = tt }
        if !light {
            info = try? await client.systemInfo()
            activity = (try? await client.activityLog()) ?? activity
        }
    }

    private static func order(_ a: AdminSession, _ b: AdminSession) -> Bool {
        let wa = a.nowPlayingItem != nil, wb = b.nowPlayingItem != nil
        if wa != wb { return wa }
        return (a.userName ?? "") < (b.userName ?? "")
    }

    public var watching: [AdminSession] { sessions.filter { $0.nowPlayingItem != nil } }
    public var idle: [AdminSession] { sessions.filter { $0.nowPlayingItem == nil } }

    /// The library scan task, for its progress.
    public var scanTask: ServerTask? { tasks.first { $0.key == "RefreshLibrary" } }

    public func control(_ s: AdminSession, _ command: String) async {
        await run("Couldn't \(command.lowercased()) playback") { try await $0.sessionPlayback(s.id, command) }
        try? await Task.sleep(for: .seconds(1))
        await load(light: true)
    }

    public func sendMessage(_ s: AdminSession, _ text: String) async {
        await run("Couldn't send the message") { try await $0.sendMessage(s.id, header: "Message from \(Session.shared.userName ?? "your server")", text: text) }
        if message == nil { message = "Message sent to \(s.deviceName ?? "the device")." }
    }

    public func scanLibraries() async {
        await run("Couldn't start the scan") { try await $0.scanAllLibraries() }
        try? await Task.sleep(for: .seconds(1))
        await load(light: true)
    }

    public func toggle(_ task: ServerTask) async {
        await run("Couldn't change \(task.name)") { c in
            if task.isRunning { try await c.stopTask(task.id) } else { try await c.startTask(task.id) }
        }
        try? await Task.sleep(for: .seconds(1))
        await load(light: true)
    }

    public func restart() async {
        await run("Couldn't restart the server") { try await $0.restartServer() }
        if message == nil { message = "The server is restarting. It'll be back in a minute or so." }
    }

    private func run(_ failure: String, _ work: (JellyfinClient) async throws -> Void) async {
        guard let client = Session.shared.client else { return }
        do { try await work(client); message = nil }
        catch JellyfinError.http(let code) where code == 403 { message = "\(failure): your account isn't an administrator." }
        catch { message = "\(failure): \(error.localizedDescription)" }
    }
}
