import SwiftUI
import Charts
import CineraCore

struct MacStatsView: View {
    @State private var paywall = false
    private var stats: WatchStats { WatchStats.shared }

    var body: some View {
        Group {
            if !ProStore.shared.isPro {
                ContentUnavailableView {
                    Label("Watch Stats", systemImage: "chart.bar.xaxis")
                } description: {
                    Text("Hours watched, favourite genres, top shows and streaks.")
                } actions: {
                    Button("Unlock with Cinera Pro") { paywall = true }.buttonStyle(.borderedProminent)
                }
            } else if let s = stats.summary {
                content(s)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if stats.isCached, let d = stats.lastUpdated {
                            Label("Offline · last updated \(d.formatted(.relative(presentation: .named)))", systemImage: "clock.arrow.circlepath")
                                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Color.cineraSurface, in: Capsule())
                                .padding(.vertical, 6)
                        }
                    }
            } else if stats.isCached == false && Connectivity.shared.isOffline {
                ContentUnavailableView("No Saved Stats", systemImage: "wifi.slash",
                                       description: Text("Open Watch Stats once while connected to save them for offline."))
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Stats")
        .toolbar {
            if ProStore.shared.isPro {
                @Bindable var st = stats
                Picker("Period", selection: $st.year) {
                    Text("All Time").tag(Int?.none)
                    ForEach(stats.availableYears, id: \.self) { Text(String($0)).tag(Int?.some($0)) }
                }
                Button { Task { await stats.load(force: true) } } label: { Image(systemName: "arrow.clockwise") }
            }
        }
        .task { if ProStore.shared.isPro && stats.summary == nil { await stats.load() } }
        .sheet(isPresented: $paywall) { MacPaywall() }
    }

    private func content(_ s: WatchStats.Summary) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 14) {
                    tile("\(Int(s.totalHours.rounded()))", "hours", "clock")
                    tile("\(s.films)", "films", "film")
                    tile("\(s.episodes)", "episodes", "tv")
                    tile("\(s.shows)", "shows", "square.stack")
                    tile("\(s.currentStreak)", "day streak", "flame")
                    tile("\(s.longestStreak)", "best streak", "trophy")
                }
                HStack(alignment: .top, spacing: 18) {
                    if !s.byMonth.isEmpty && s.year == nil {
                        card("Last 12 Months") {
                            Chart(s.byMonth, id: \.0) { m in
                                BarMark(x: .value("Month", m.0, unit: .month), y: .value("Hours", m.1))
                                    .foregroundStyle(Color.cineraAccent.gradient).cornerRadius(4)
                            }
                            .frame(height: 220)
                        }
                    }
                    if !s.topGenres.isEmpty {
                        card("Top Genres") {
                            Chart(s.topGenres, id: \.0) { g in
                                BarMark(x: .value("Titles", g.1), y: .value("Genre", g.0))
                                    .foregroundStyle(Color.cineraAccent.gradient).cornerRadius(4)
                            }
                            .frame(height: 220)
                        }
                    }
                }
                if !s.topShows.isEmpty {
                    card("Most-Watched Shows") {
                        ForEach(Array(s.topShows.enumerated()), id: \.offset) { i, show in
                            HStack {
                                Text("\(i + 1)").font(.headline.monospacedDigit()).foregroundStyle(Color.cineraAccent).frame(width: 24)
                                Text(show.0)
                                Spacer()
                                Text("\(show.1) episodes").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .padding(32)
        }
    }

    private func tile(_ v: String, _ label: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).foregroundStyle(Color.cineraAccent)
            Text(v).font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .cineraGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func card<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cineraGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
