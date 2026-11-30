import Foundation
import Observation

/// Live TV: channels with a programme guide, recordings and scheduled
/// recordings. Only shown when the server has Live TV set up with channels.
@MainActor
@Observable
public final class LiveTVStore {
    public static let shared = LiveTVStore()

    /// The server has Live TV with at least one channel this user can watch.
    public private(set) var isAvailable = false
    public private(set) var channels: [LiveChannel] = []
    /// Programmes by channel id, from now for the guide window.
    public private(set) var guide: [String: [BaseItem]] = [:]
    public private(set) var recordings: [BaseItem] = []
    public private(set) var timers: [LiveTimer] = []
    public private(set) var seriesTimers: [LiveSeriesTimer] = []
    /// Programmes that belong to a series (can be recorded as a series).
    public private(set) var seriesPrograms: Set<String> = []
    public private(set) var isLoading = false
    public private(set) var error: String?
    public private(set) var loadedAt: Date?

    /// How far ahead the guide reaches.
    public static let guideHours: Double = 12

    private init() {}

    /// Cheap check used to show or hide the Live TV section.
    public func checkAvailability() async {
        guard let client = Session.shared.client, !Connectivity.shared.isOffline else { isAvailable = false; return }
        guard let info = try? await client.liveTVInfo(), info.isEnabled == true else { isAvailable = false; return }
        let some = (try? await client.liveChannels(limit: 1)) ?? []
        isAvailable = !some.isEmpty
    }

    public func load(force: Bool = false) async {
        guard let client = Session.shared.client, !Connectivity.shared.isOffline else { return }
        if !force, let loadedAt, Date().timeIntervalSince(loadedAt) < 60 { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let ch = try await client.liveChannels()
            channels = ch
            isAvailable = !ch.isEmpty
            let now = Date()
            let result = try? await client.liveProgramsWithFlags(channelIds: nil, from: now,
                                                                  to: now.addingTimeInterval(Self.guideHours * 3600))
            let programs = result?.items ?? []
            seriesPrograms = result?.series ?? []
            seriesTimers = (try? await client.liveSeriesTimers()) ?? []
            var byChannel: [String: [BaseItem]] = [:]
            for p in programs {
                guard let c = p.channelId else { continue }
                byChannel[c, default: []].append(p)
            }
            for (k, v) in byChannel { byChannel[k] = v.sorted(by: Self.earlier) }
            guide = byChannel
            recordings = (try? await client.liveRecordings()) ?? []
            let t: [LiveTimer] = (try? await client.liveTimers()) ?? []
            timers = t.sorted { a, b in (a.startDate ?? .distantPast) < (b.startDate ?? .distantPast) }
            loadedAt = Date()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private static func earlier(_ a: BaseItem, _ b: BaseItem) -> Bool {
        (a.startDate ?? .distantPast) < (b.startDate ?? .distantPast)
    }

    /// The programme on now and the one after, for a channel.
    public func nowAndNext(_ channel: LiveChannel) -> (now: BaseItem?, next: BaseItem?) {
        let now = Date()
        let list = guide[channel.id] ?? []
        let current = list.first { ($0.startDate ?? .distantFuture) <= now && now < ($0.endDate ?? .distantPast) } ?? channel.currentProgram
        let next = list.first { ($0.startDate ?? .distantPast) >= (current?.endDate ?? now) }
        return (current, next)
    }

    public func isScheduled(_ program: BaseItem) -> Bool {
        program.timerId != nil || timers.contains { $0.programId == program.id }
    }

    public func record(_ program: BaseItem) async throws {
        guard let client = Session.shared.client else { throw JellyfinError.message("Not connected.") }
        try await client.recordProgram(program.id)
        await load(force: true)
    }

    public func cancelRecording(of program: BaseItem) async throws {
        guard let client = Session.shared.client else { throw JellyfinError.message("Not connected.") }
        guard let id = program.timerId ?? timers.first(where: { $0.programId == program.id })?.id else { return }
        try await client.cancelTimer(id)
        await load(force: true)
    }

    public func isSeries(_ program: BaseItem) -> Bool { seriesPrograms.contains(program.id) }

    public func isSeriesScheduled(_ program: BaseItem) -> Bool { program.seriesTimerId != nil }

    public func recordSeries(_ program: BaseItem) async throws {
        guard let client = Session.shared.client else { throw JellyfinError.message("Not connected.") }
        try await client.recordSeries(program.id)
        await load(force: true)
    }

    public func cancel(_ series: LiveSeriesTimer) async throws {
        guard let client = Session.shared.client else { throw JellyfinError.message("Not connected.") }
        try await client.cancelSeriesTimer(series.id)
        await load(force: true)
    }

    public func cancel(_ timer: LiveTimer) async throws {
        guard let client = Session.shared.client else { throw JellyfinError.message("Not connected.") }
        try await client.cancelTimer(timer.id)
        await load(force: true)
    }

    public func reset() {
        isAvailable = false
        channels = []; guide = [:]; recordings = []; timers = []; seriesTimers = []; seriesPrograms = []
        loadedAt = nil
    }
}

public extension BaseItem {
    /// 0…1 through a programme that's on now.
    var programProgress: Double? {
        guard let s = startDate, let e = endDate, e > s else { return nil }
        let p = Date().timeIntervalSince(s) / e.timeIntervalSince(s)
        return (0...1).contains(p) ? p : nil
    }

    /// "21:00 – 22:30".
    var programTimes: String? {
        guard let s = startDate, let e = endDate else { return nil }
        let f = Date.FormatStyle(date: .omitted, time: .shortened)
        return "\(s.formatted(f)) \u{2013} \(e.formatted(f))"
    }
}
