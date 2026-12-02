import Foundation
import Observation

/// Handoff between devices through the server: what this user is watching
/// on their other devices (for the Home row), taking it over here, and, on
/// the device it moved from, stopping and saying where it went.
@MainActor
@Observable
public final class PlaybackHandoff {
    public static let shared = PlaybackHandoff()

    /// This user's playback on other devices, on this server.
    public private(set) var elsewhere: [AdminSession] = []
    /// Shown as an alert on this device after playback moved away.
    public var notice: String?

    @ObservationIgnored weak var player: PlayerController?
    @ObservationIgnored private var lastMessage: (text: String, at: Date)?

    private init() {}

    // MARK: Watching elsewhere

    public func refresh() async {
        guard let client = Session.shared.client, !Connectivity.shared.isOffline,
              let me = Session.shared.current?.userId else { elsewhere = []; return }
        let all = (try? await client.activeSessions(within: 120)) ?? []
        elsewhere = all.filter {
            $0.userId == me && $0.deviceId != AppIdentity.deviceId && $0.nowPlayingItem != nil
                && $0.nowPlayingItem?.isPlayable == true
        }
    }

    /// Where the other device is up to now (it reports every few seconds).
    public func position(of s: AdminSession) -> TimeInterval {
        let base = TimeInterval(s.playState?.positionTicks ?? 0) / 10_000_000
        guard s.playState?.isPaused != true, let checked = s.lastPlaybackCheckIn else { return base }
        return base + min(max(Date().timeIntervalSince(checked), 0), 30)
    }

    /// Plays it here from where it is, and stops it on the other device
    /// (telling it where it went). Returns the item and start position.
    public func takeOver(_ s: AdminSession) async -> (item: BaseItem, start: TimeInterval)? {
        guard let client = Session.shared.client, let now = s.nowPlayingItem else { return nil }
        let start = max(position(of: s) - 2, 0)
        let item = (try? await client.item(now.id)) ?? now
        let here = AppIdentity.deviceName
        try? await client.sendMessage(s.id, header: "Playback handed off", text: "\(Fmt.title(now)) is now playing on \(here).")
        try? await client.sessionPlayback(s.id, "Stop")
        DebugLog.write("[Handoff] took over \(now.id) from \(s.deviceName ?? s.id) at \(Int(start))s")
        elsewhere.removeAll { $0.id == s.id }
        return (item, start)
    }

    /// Dock Handoff: the other device is known by its device id.
    func stopOtherDevice(deviceId: String, itemId: String) async {
        guard let client = Session.shared.client, deviceId != AppIdentity.deviceId else { return }
        let all = (try? await client.activeSessions(within: 300)) ?? []
        guard let s = all.first(where: { $0.deviceId == deviceId && $0.nowPlayingItem?.id == itemId }) else { return }
        try? await client.sendMessage(s.id, header: "Playback handed off", text: "Now playing on \(AppIdentity.deviceName).")
        try? await client.sessionPlayback(s.id, "Stop")
    }

    // MARK: On the device it moved from

    func playerStarted(_ p: PlayerController) { player = p }
    func playerStopped(_ p: PlayerController) { if player === p { player = nil } }

    func handleSocket(type: String, obj: [String: Any]) {
        guard let data = obj["Data"] as? [String: Any] else { return }
        if type == "GeneralCommand" {
            let name = data["Name"] as? String
            let args = data["Arguments"] as? [String: Any] ?? [:]
            if name == "DisplayMessage", let text = args["Text"] as? String {
                lastMessage = (text, Date())
                // A message on its own (not a handoff) is still shown.
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    if let m = self.lastMessage, m.text == text {
                        self.notice = text
                        self.lastMessage = nil
                    }
                }
            }
        } else if type == "Playstate" {
            let command = data["Command"] as? String
            DebugLog.write("[Handoff] remote \(command ?? "-")")
            guard let p = player else { return }
            switch command {
            case "Stop":
                let text = lastMessage.flatMap { Date().timeIntervalSince($0.at) < 10 ? $0.text : nil }
                lastMessage = nil
                p.stopForHandoff()
                notice = text ?? "Playback was handed off to another device."
            case "Pause": p.pause()
            case "Unpause": p.play()
            default: break
            }
        }
    }
}
