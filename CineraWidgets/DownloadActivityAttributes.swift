#if os(iOS)
import ActivityKit
import Foundation

/// Live Activity for downloads: shared by the app (which starts and updates
/// it) and the widget extension (which draws it).
struct DownloadActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// The title downloading now (or the last one finished).
        var title: String
        /// Show and episode, when it's an episode.
        var subtitle: String?
        /// Titles still to finish, including the current one.
        var remaining: Int
        /// The whole batch, 0…1.
        var progress: Double
        /// "1.2 GB of 3.4 GB".
        var detail: String
        var paused: Bool
        var finished: Bool
    }
}
#endif
