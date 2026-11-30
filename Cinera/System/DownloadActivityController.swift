import ActivityKit
import CineraCore
import UIKit

/// Shows download progress on the Lock Screen and in the Dynamic Island.
/// A Live Activity can only start while Cinera is open; it then follows
/// the batch until every title in it finishes. While Cinera is in the
/// background iOS only lets it update when the app is woken (for example
/// when a download finishes).
@MainActor
final class DownloadActivityController {
    static let shared = DownloadActivityController()

    static let enabledKey = "dl.liveActivity"
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            if !newValue { shared.endNow() }
        }
    }

    private var activity: Activity<DownloadActivityAttributes>?
    /// Titles in the current batch (so finished ones still count towards the bar).
    private var batch: Set<String> = []
    private var lastState: DownloadActivityAttributes.ContentState?
    private var lastPush = Date.distantPast
    private var loop: Task<Void, Never>?

    private init() {}

    func start() {
        guard loop == nil else { return }
        // Activities left from a previous run can't be followed reliably.
        for a in Activity<DownloadActivityAttributes>.activities {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func tick() {
        let dl = DownloadManager.shared
        let active = dl.activeDownloads
        for r in active { batch.insert(r.id) }
        let records = batch.compactMap { dl.record(for: $0) }.filter { !Self.failed($0) }
        batch = Set(records.map(\.id))

        guard let activity else {
            if active.isEmpty { batch = []; return }
            guard Self.isEnabled, UIApplication.shared.applicationState == .active,
                  ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            let state = Self.state(for: records, paused: dl.allPaused)
            do {
                self.activity = try Activity.request(attributes: DownloadActivityAttributes(),
                                                     content: .init(state: state, staleDate: nil))
                lastState = state
                lastPush = Date()
            } catch {
                DebugLog.write("[LiveActivity] couldn't start: \(error.localizedDescription)")
            }
            return
        }

        if activity.activityState == .dismissed || activity.activityState == .ended {
            // Swiped away: don't bring it back until this batch is done.
            if active.isEmpty { self.activity = nil; batch = [] }
            return
        }

        // Everything in the batch was removed: nothing to report.
        if records.isEmpty { endNow(); return }
        let state = Self.state(for: records, paused: dl.allPaused)
        if state.finished {
            let final = state
            Task { await activity.end(.init(state: final, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(5 * 60))) }
            self.activity = nil
            batch = []
            lastState = nil
            return
        }
        // Small changes at most every few seconds; title or pause changes straight away.
        let big = state.title != lastState?.title || state.paused != lastState?.paused || state.remaining != lastState?.remaining
        guard state != lastState, big || Date().timeIntervalSince(lastPush) > 3 else { return }
        lastState = state
        lastPush = Date()
        Task { await activity.update(.init(state: state, staleDate: nil)) }
    }

    private func endNow() {
        guard let activity else { return }
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
        self.activity = nil
        batch = []
        lastState = nil
    }

    private static func failed(_ r: DownloadRecord) -> Bool {
        if case .failed = r.state { return true }
        return false
    }

    private static func state(for records: [DownloadRecord], paused: Bool) -> DownloadActivityAttributes.ContentState {
        let remaining = records.filter { !$0.isComplete }
        let current = remaining.first { $0.state == .downloading }
            ?? remaining.max { $0.progress < $1.progress }
            ?? records.max { $0.addedAt < $1.addedAt }
        var written: Int64 = 0, expected: Int64 = 0
        for r in records {
            let total = max(r.bytesExpected, r.bytesWritten)
            expected += total
            written += r.isComplete ? total : min(r.bytesWritten, total)
        }
        let item = current?.item
        let title: String
        var subtitle: String?
        if let item, item.isEpisode {
            title = item.seriesName ?? item.displayName
            subtitle = [item.episodeCode, item.displayName].compactMap { $0 }.joined(separator: " \u{00B7} ")
        } else {
            title = item.map { Fmt.title($0) } ?? "Downloads"
        }
        let allPaused = paused || (!remaining.isEmpty && remaining.allSatisfy { $0.state == .paused })
        return .init(title: title, subtitle: subtitle, remaining: remaining.count,
                     progress: expected > 0 ? min(Double(written) / Double(expected), 1) : 0,
                     detail: "\(written.byteString) of \(expected.byteString)",
                     paused: allPaused, finished: remaining.isEmpty)
    }
}
