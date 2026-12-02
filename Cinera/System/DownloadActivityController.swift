import ActivityKit
import BackgroundTasks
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

    /// iOS 26: ask iOS to keep Cinera running until the batch finishes.
    static let keepRunningKey = "dl.keepRunning"
    static var keepRunning: Bool {
        get { UserDefaults.standard.object(forKey: keepRunningKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: keepRunningKey)
            if !newValue, #available(iOS 26.0, *) { shared.continued.end(success: false) }
        }
    }
    static var canKeepRunning: Bool {
        if #available(iOS 26.0, *) { return true } else { return false }
    }
    /// The continued-processing task (typed loosely for iOS 18).
    private var continuedBox: AnyObject?

    @available(iOS 26.0, *)
    private var continued: DownloadContinuedTask {
        if let c = continuedBox as? DownloadContinuedTask { return c }
        let c = DownloadContinuedTask()
        continuedBox = c
        return c
    }

    /// Run a check now (e.g. the background session just woke the app).
    func refresh() { tick() }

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
        if #available(iOS 26.0, *) { updateContinued(records: records, active: !active.isEmpty, paused: dl.allPaused) }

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

    @available(iOS 26.0, *)
    private func updateContinued(records: [DownloadRecord], active: Bool, paused: Bool) {
        let c = continued
        guard !records.isEmpty else { c.end(success: true); return }
        let state = Self.state(for: records, paused: paused)
        if !c.isActive, !state.finished, active, Self.keepRunning,
           UIApplication.shared.applicationState == .active {
            c.begin(state)
        }
        c.update(state)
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

/// iOS 26 continued-processing task for a download batch. It keeps Cinera
/// running after the user leaves it, so progress, artwork, subtitles and
/// the Live Activity stay up to date. iOS shows its own progress for the
/// task and can stop it at any time (or the user can); the downloads
/// themselves carry on in the background session either way.
@available(iOS 26.0, *)
@MainActor
final class DownloadContinuedTask {
    static let prefix = "com.giantmushroom.cinera.downloads."
    private static let units: Int64 = 1000

    private var task: BGContinuedProcessingTask?
    private var submittedId: String?
    /// iOS refused or stopped the task: don't ask again until this batch ends.
    private var givenUp = false
    private var shownTitle: (String, String)?

    var isActive: Bool { submittedId != nil || givenUp }

    func begin(_ state: DownloadActivityAttributes.ContentState) {
        let id = Self.prefix + UUID().uuidString
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let task = t as? BGContinuedProcessingTask, let self, self.submittedId == id else {
                    t.setTaskCompleted(success: false); return
                }
                self.attach(task)
            }
        }
        guard registered else {
            DebugLog.write("[ContinuedTask] couldn't register \(id)")
            givenUp = true
            return
        }
        let (title, subtitle) = Self.text(for: state)
        let req = BGContinuedProcessingTaskRequest(identifier: id, title: title, subtitle: subtitle)
        req.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(req)
            submittedId = id
            shownTitle = (title, subtitle)
            DebugLog.write("[ContinuedTask] submitted")
        } catch {
            DebugLog.write("[ContinuedTask] submit failed: \(error)")
            givenUp = true
        }
    }

    private func attach(_ t: BGContinuedProcessingTask) {
        task = t
        t.progress.totalUnitCount = Self.units
        t.expirationHandler = { [weak self] in
            Task { @MainActor in
                DebugLog.write("[ContinuedTask] expired")
                self?.task?.setTaskCompleted(success: false)
                self?.task = nil
                self?.givenUp = true
            }
        }
        DownloadActivityController.shared.refresh()
    }

    func update(_ state: DownloadActivityAttributes.ContentState) {
        guard let task else { return }
        if state.finished { end(success: true); return }
        task.progress.completedUnitCount = Int64(state.progress * Double(Self.units))
        let text = Self.text(for: state)
        if shownTitle?.0 != text.0 || shownTitle?.1 != text.1 {
            task.updateTitle(text.0, subtitle: text.1)
            shownTitle = text
        }
    }

    /// The batch finished or was cleared: stop the task and reset.
    func end(success: Bool) {
        if let task {
            if success { task.progress.completedUnitCount = Self.units }
            task.setTaskCompleted(success: success)
            DebugLog.write("[ContinuedTask] ended (success: \(success))")
        }
        task = nil
        submittedId = nil
        givenUp = false
        shownTitle = nil
    }

    private static func text(for s: DownloadActivityAttributes.ContentState) -> (String, String) {
        let title = s.paused ? "Downloads Paused"
            : s.remaining == 1 ? "Downloading 1 title" : "Downloading \(s.remaining) titles"
        let subtitle = [s.title, s.subtitle].compactMap { $0 }.joined(separator: " \u{00B7} ")
        return (title, subtitle)
    }
}
