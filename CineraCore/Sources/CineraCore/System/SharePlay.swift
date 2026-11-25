import Foundation
import GroupActivities
import AVFoundation
import Observation

/// "Watch Together": everyone on the call plays the same title from the same
/// Jellyfin server, kept in sync by AVPlaybackCoordinator.
public struct WatchTogether: GroupActivity {
    public static let activityIdentifier = "com.giantmushroom.cinera.watch-together"

    public let itemId: String
    public let serverId: String?
    public let title: String

    public var metadata: GroupActivityMetadata {
        var m = GroupActivityMetadata()
        m.title = title
        m.subtitle = "Cinera"
        m.type = .watchTogether
        return m
    }
}

@MainActor
@Observable
public final class SharePlayManager {
    public static let shared = SharePlayManager()

    public private(set) var session: GroupSession<WatchTogether>?
    public private(set) var isEligible = false
    public var lastError: String?

    @ObservationIgnored private let observer = GroupStateObserver()
    @ObservationIgnored private var listening = false

    private init() {}

    /// Starts listening for sessions (call once at launch).
    public func start() {
        guard !listening else { return }
        listening = true
        isEligible = observer.isEligibleForGroupSession
        Task {
            for await eligible in observer.$isEligibleForGroupSession.values {
                isEligible = eligible
            }
        }
        Task {
            for await session in WatchTogether.sessions() {
                accept(session)
            }
        }
    }

    private func accept(_ s: GroupSession<WatchTogether>) {
        if let mine = Session.shared.serverId, let theirs = s.activity.serverId, mine != theirs {
            lastError = "\(s.activity.title) is on a server you're not signed in to."
            return
        }
        session?.leave()
        session = s
        s.join()
        Task { await DeepLink.shared.play(id: s.activity.itemId) }
        Task {
            for await state in s.$state.values {
                if case .invalidated = state, session === s { session = nil }
            }
        }
    }

    /// Offers the current title to the FaceTime call.
    public func share(_ item: BaseItem) async {
        let activity = WatchTogether(itemId: item.id, serverId: Session.shared.serverId, title: Fmt.title(item))
        do {
            _ = try await activity.activate()
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Hooks a player into the session when it's playing the shared title.
    func coordinate(_ player: AVPlayer, itemId: String) {
        guard let session, session.activity.itemId == itemId else { return }
        player.playbackCoordinator.coordinateWithSession(session)
    }

    public func leave() {
        session?.leave()
        session = nil
    }
}
