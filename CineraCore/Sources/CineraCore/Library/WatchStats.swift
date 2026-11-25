import Foundation
import Observation

/// Viewing statistics from the server's watch history (Pro).
@MainActor
@Observable
public final class WatchStats {
    public static let shared = WatchStats()

    public struct Summary: Sendable {
        public var totalHours: Double = 0
        public var films = 0
        public var episodes = 0
        public var shows = 0
        public var topGenres: [(String, Int)] = []
        public var topShows: [(String, Int)] = []
        public var byYear: [(Int, Double)] = []      // year, hours
        public var byMonth: [(Date, Double)] = []    // last 12 months, hours
        public var longestStreak = 0
        public var currentStreak = 0
        public var year: Int?
    }

    public private(set) var summary: Summary?
    public private(set) var loading = false
    /// nil = all time.
    public var year: Int? { didSet { if oldValue != year { Task { await load() } } } }
    @ObservationIgnored private var cache: [BaseItem] = []

    private init() {}

    public func load(force: Bool = false) async {
        guard let client = Session.shared.client else { return }
        loading = true
        defer { loading = false }
        if cache.isEmpty || force {
            var q = JellyfinClient.ItemQuery(types: [.movie, .episode])
            q.filter = .watched
            q.sort = .lastPlayed
            q.ascending = false
            q.fields = "Genres,RunTimeTicks,SeriesName"
            cache = (try? await client.items(q).items) ?? []
        }
        summary = Self.compute(cache, year: year)
    }

    nonisolated static func compute(_ all: [BaseItem], year: Int?) -> Summary {
        let cal = Calendar.current
        let items = all.filter { i in
            guard let year else { return true }
            return i.userData?.lastPlayedDate.map { cal.component(.year, from: $0) == year } ?? false
        }
        var s = Summary()
        s.year = year
        func hours(_ i: BaseItem) -> Double { (i.runtime ?? 0) / 3600 * Double(max(i.userData?.playCount ?? 1, 1)) }
        s.totalHours = items.reduce(0) { $0 + hours($1) }
        s.films = items.filter(\.isMovie).count
        let eps = items.filter(\.isEpisode)
        s.episodes = eps.count
        var showCounts: [String: Int] = [:]
        for e in eps { showCounts[e.seriesName ?? "Unknown", default: 0] += 1 }
        s.shows = showCounts.count
        s.topShows = showCounts.sorted { $0.value > $1.value }.prefix(5).map { ($0.key, $0.value) }
        var genres: [String: Int] = [:]
        for i in items { for g in i.genres ?? [] { genres[g, default: 0] += 1 } }
        s.topGenres = genres.sorted { $0.value > $1.value }.prefix(6).map { ($0.key, $0.value) }

        var perYear: [Int: Double] = [:]
        var perMonth: [Date: Double] = [:]
        var days = Set<Date>()
        for i in all {
            guard let d = i.userData?.lastPlayedDate else { continue }
            perYear[cal.component(.year, from: d), default: 0] += hours(i)
            if let m = cal.date(from: cal.dateComponents([.year, .month], from: d)) { perMonth[m, default: 0] += hours(i) }
            days.insert(cal.startOfDay(for: d))
        }
        s.byYear = perYear.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        let cutoff = cal.date(byAdding: .month, value: -11, to: cal.date(from: cal.dateComponents([.year, .month], from: Date()))!)!
        s.byMonth = perMonth.filter { $0.key >= cutoff }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }

        let sorted = days.sorted()
        var run = 0, best = 0
        var prev: Date?
        for d in sorted {
            if let p = prev, cal.dateComponents([.day], from: p, to: d).day == 1 { run += 1 } else { run = 1 }
            best = max(best, run)
            prev = d
        }
        s.longestStreak = best
        var cur = 0
        var day = cal.startOfDay(for: Date())
        if !days.contains(day) { day = cal.date(byAdding: .day, value: -1, to: day)! }
        while days.contains(day) { cur += 1; day = cal.date(byAdding: .day, value: -1, to: day)! }
        s.currentStreak = cur
        return s
    }

    public var availableYears: [Int] {
        let cal = Calendar.current
        return Array(Set(cache.compactMap { $0.userData?.lastPlayedDate.map { cal.component(.year, from: $0) } })).sorted(by: >)
    }
}
