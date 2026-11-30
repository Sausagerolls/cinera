import SwiftUI
import Charts
import CineraCore

/// Watch statistics (Pro).
struct StatsView: View {
    @State private var showPaywall = false
    private var stats: WatchStats { WatchStats.shared }

    var body: some View {
        Group {
            if !ProStore.shared.isPro {
                ContentUnavailableView {
                    Label("Watch Stats", systemImage: "chart.bar.xaxis")
                } description: {
                    Text("See your hours watched, favourite genres, top shows and viewing streaks.")
                } actions: {
                    Button("Unlock with Cinera Pro") { showPaywall = true }.buttonStyle(.borderedProminent)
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
        .navigationTitle("Watch Stats")
        .toolbar {
            if ProStore.shared.isPro {
                Menu {
                    @Bindable var st = stats
                    Picker("Period", selection: $st.year) {
                        Text("All Time").tag(Int?.none)
                        ForEach(stats.availableYears, id: \.self) { Text(String($0)).tag(Int?.some($0)) }
                    }
                } label: { Label(stats.year.map(String.init) ?? "All Time", systemImage: "calendar") }
            }
        }
        .task { if ProStore.shared.isPro && stats.summary == nil { await stats.load() } }
        .refreshable { await stats.load(force: true) }
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }

    private func content(_ s: WatchStats.Summary) -> some View {
        ScrollView {
            VStack(spacing: 18) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    tile("\(Int(s.totalHours.rounded()))", "hours watched", "clock")
                    tile("\(s.films)", "films", "film")
                    tile("\(s.episodes)", "episodes", "tv")
                    tile("\(s.shows)", "shows", "square.stack")
                    tile("\(s.currentStreak)", "day streak", "flame")
                    tile("\(s.longestStreak)", "longest streak", "trophy")
                }
                if !s.byMonth.isEmpty && s.year == nil {
                    card("Last 12 Months") {
                        Chart(s.byMonth, id: \.0) { m in
                            BarMark(x: .value("Month", m.0, unit: .month), y: .value("Hours", m.1))
                                .foregroundStyle(Color.cineraAccent.gradient)
                                .cornerRadius(4)
                        }
                        .chartXAxis { AxisMarks(values: .stride(by: .month, count: 2)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
                        .frame(height: 180)
                    }
                }
                if !s.topGenres.isEmpty {
                    card("Top Genres") {
                        Chart(s.topGenres, id: \.0) { g in
                            BarMark(x: .value("Titles", g.1), y: .value("Genre", g.0))
                                .foregroundStyle(Color.cineraAccent.gradient)
                                .cornerRadius(4)
                                .annotation(position: .trailing) { Text("\(g.1)").font(.caption2).foregroundStyle(.secondary) }
                        }
                        .chartXAxis(.hidden)
                        .frame(height: CGFloat(s.topGenres.count) * 34)
                    }
                }
                if !s.topShows.isEmpty {
                    card("Most-Watched Shows") {
                        ForEach(Array(s.topShows.enumerated()), id: \.offset) { i, show in
                            HStack {
                                Text("\(i + 1)").font(.headline.monospacedDigit()).foregroundStyle(Color.cineraAccent).frame(width: 24)
                                Text(show.0).lineLimit(1)
                                Spacer()
                                Text("\(show.1) ep").foregroundStyle(.secondary).font(.subheadline)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                Text("Based on titles marked as watched on your server.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(20)
        }
    }

    private func tile(_ value: String, _ label: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).foregroundStyle(Color.cineraAccent)
            Text(value).font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .cineraGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func card<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cineraGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
