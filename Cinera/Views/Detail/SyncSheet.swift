import SwiftUI
import CineraCore

struct SyncSheetConfig: Identifiable {
    let id = UUID()
    var preselectedSeasons: [String]
}

/// Choose how much of a show to download.
struct SyncSheet: View {
    let series: BaseItem
    let seasons: [BaseItem]
    let config: SyncSheetConfig

    enum Mode: String, CaseIterable, Identifiable {
        case all, seasons, unwatched, nextN, episodes
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "Entire Show"
            case .seasons: return "Choose Seasons"
            case .unwatched: return "All Unwatched"
            case .nextN: return "Next Unwatched"
            case .episodes: return "Choose Episodes"
            }
        }
        var icon: String {
            switch self {
            case .all: return "square.stack.3d.up.fill"
            case .seasons: return "rectangle.stack"
            case .unwatched: return "eye.slash"
            case .nextN: return "forward.end.alt"
            case .episodes: return "checklist"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .nextN
    @State private var chosenSeasons: Set<String> = []
    @State private var chosenEpisodes: Set<String> = []
    @State private var nextCount = 5
    @State private var quality = DownloadManager.shared.defaultQuality
    @State private var keepSynced = false
    @State private var allEpisodes: [BaseItem] = []
    @State private var loading = true
    @State private var busy = false
    @State private var error: String?
    @State private var showPaywall = false

    private var pro: Bool { ProStore.shared.isPro }

    var body: some View {
        NavigationStack {
            Form {
                Section("What to Download") {
                    ForEach(Mode.allCases) { m in
                        Button { withAnimation(.snappy) { mode = m } } label: {
                            HStack(spacing: 14) {
                                Image(systemName: m.icon)
                                    .foregroundStyle(mode == m ? Color.cineraAccent : .secondary)
                                    .frame(width: 26)
                                Text(m.title).foregroundStyle(.primary)
                                Spacer()
                                if mode == m {
                                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Color.cineraAccent)
                                }
                            }
                        }
                    }
                    if mode == .nextN {
                        Stepper("Next \(nextCount) episode\(nextCount == 1 ? "" : "s")", value: $nextCount, in: 1...30)
                    }
                }

                if mode == .seasons {
                    Section("Seasons") {
                        ForEach(seasons) { s in
                            Toggle(isOn: Binding(get: { chosenSeasons.contains(s.id) },
                                                 set: { if $0 { chosenSeasons.insert(s.id) } else { chosenSeasons.remove(s.id) } })) {
                                VStack(alignment: .leading) {
                                    Text(s.displayName)
                                    let eps = allEpisodes.filter { $0.seasonId == s.id }
                                    if !eps.isEmpty {
                                        Text("\(eps.count) episodes · \(eps.filter { !$0.isPlayed }.count) unwatched")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }

                if mode == .episodes {
                    ForEach(seasons) { s in
                        let eps = allEpisodes.filter { $0.seasonId == s.id }
                        if !eps.isEmpty {
                            Section(s.displayName) {
                                ForEach(eps) { e in
                                    Toggle(isOn: Binding(get: { chosenEpisodes.contains(e.id) },
                                                         set: { if $0 { chosenEpisodes.insert(e.id) } else { chosenEpisodes.remove(e.id) } })) {
                                        HStack {
                                            Text("\(e.indexNumber ?? 0). \(e.displayName)").lineLimit(1)
                                            if e.isPlayed { Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary).font(.caption) }
                                            if DownloadManager.shared.isDownloaded(e.id) {
                                                Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.cineraAccent).font(.caption)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Section {
                    Picker("Quality", selection: $quality) {
                        ForEach(DownloadQuality.allCases) { Text($0.label).tag($0) }
                    }
                } footer: {
                    Text("Original keeps the file as it is when this device can play it. Otherwise your server converts it to MP4.")
                }

                if mode != .episodes {
                    Section {
                        Toggle(isOn: Binding(get: { keepSynced && pro }, set: { v in
                            if pro { keepSynced = v } else { showPaywall = true }
                        })) {
                            HStack {
                                Label("Smart Sync", systemImage: "arrow.triangle.2.circlepath")
                                if !pro { ProBadge() }
                            }
                        }
                    } footer: {
                        Text(mode == .nextN || mode == .unwatched
                             ? "New episodes download automatically and watched ones are removed to save space."
                             : "New episodes download automatically as they're added to your server.")
                    }
                }

                if let error {
                    Section { Text(error).foregroundStyle(.red).font(.footnote) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(CineraBackground())
            .navigationTitle(series.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) { footer }
            .task { await loadEpisodes() }
            .sheet(isPresented: $showPaywall) { PaywallView() }
        }
        .onAppear {
            if !config.preselectedSeasons.isEmpty {
                mode = .seasons
                chosenSeasons = Set(config.preselectedSeasons)
            }
            if let rule = DownloadManager.shared.rules[series.id] {
                keepSynced = true
                quality = rule.quality
                if let n = rule.limit { mode = .nextN; nextCount = n }
                else if rule.unwatchedOnly { mode = .unwatched }
            }
        }
    }

    private var selection: [BaseItem] {
        switch mode {
        case .all: return allEpisodes
        case .seasons: return allEpisodes.filter { chosenSeasons.contains($0.seasonId ?? "") }
        case .unwatched: return allEpisodes.filter { !$0.isPlayed }
        case .nextN: return Array(allEpisodes.filter { !$0.isPlayed }.prefix(nextCount))
        case .episodes: return allEpisodes.filter { chosenEpisodes.contains($0.id) }
        }
    }

    private var footer: some View {
        let sel = selection.filter { !DownloadManager.shared.isDownloaded($0.id) }
        let bytes = sel.reduce(Int64(0)) { $0 + quality.estimatedSize(for: $1) }
        let free = DownloadManager.availableBytes
        return VStack(spacing: 10) {
            if loading {
                ProgressView()
            } else {
                HStack {
                    Text("\(sel.count) episode\(sel.count == 1 ? "" : "s") · ~\(bytes.byteString)")
                    Spacer()
                    if let free { Text("\(free.byteString) free").foregroundStyle(free < bytes ? .red : .secondary) }
                }
                .font(.footnote.weight(.medium))
            }
            PrimaryButton(title: sel.isEmpty && keepSynced ? "Save Smart Sync" : "Download", icon: "arrow.down",
                          busy: busy, disabled: loading || (sel.isEmpty && !keepSynced)) {
                Task { await start() }
            }
        }
        .padding(20)
        .background(.ultraThinMaterial)
    }

    private func loadEpisodes() async {
        guard let client = Session.shared.client else { return }
        allEpisodes = ((try? await client.episodes(seriesId: series.id)) ?? []).filter { $0.locationType != "Virtual" }
        loading = false
    }

    private func start() async {
        busy = true
        error = nil
        let scope: SyncScope
        var unwatched = false
        var limit: Int?
        switch mode {
        case .all: scope = .series
        case .seasons: scope = .seasons(Array(chosenSeasons))
        case .unwatched: scope = .series; unwatched = true
        case .nextN: scope = .series; limit = nextCount
        case .episodes: scope = .episodes(selection)
        }
        do {
            try await DownloadManager.shared.sync(
                SyncRequest(seriesId: series.id, scope: scope, unwatchedOnly: unwatched, limit: limit,
                            quality: quality, keepSynced: keepSynced && pro && mode != .episodes),
                series: series)
            if !keepSynced { DownloadManager.shared.removeRule(seriesId: series.id) }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
    }
}

