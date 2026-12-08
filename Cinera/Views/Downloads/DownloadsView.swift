import SwiftUI
import CineraCore

struct DownloadsView: View {
    @Environment(PlayerPresenter.self) private var presenter
    @State private var showSettings = false
    @State private var editingPlaylist: BaseItem?
    @State private var editingShow: BaseItem?
    @State private var paywall = false
    private var dl: DownloadManager { DownloadManager.shared }

    var body: some View {
        let movies = dl.downloadedMovies
        let shows = dl.downloadedSeries
        Group {
                // Always a list, so "Your Mac" shows even with nothing
                // downloaded on this device.
                List {
                    if movies.isEmpty && shows.isEmpty && dl.activeDownloads.isEmpty {
                        Section {
                            VStack(spacing: 8) {
                                Image(systemName: "arrow.down.circle").font(.largeTitle).foregroundStyle(.secondary)
                                Text("Nothing Downloaded Here").font(.headline)
                                Text("Download films and shows to watch without a connection. Look for the download button on any title.")
                                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                        }
                    } else {
                        // In a section header, not a row: a list row treats a tap
                        // anywhere as a tap on its first control (the space picker).
                        Section {
                        } header: {
                            DownloadStoragePanel { showSettings = true }
                                .textCase(nil)
                                .foregroundStyle(.primary)
                                .padding(.horizontal, -4)
                                .padding(.vertical, 4)
                        }
                    }

                    Section {
                        Picker("Simultaneous Downloads", selection: Binding(
                            get: { DownloadManager.shared.maxConcurrent },
                            set: { DownloadManager.shared.maxConcurrent = $0 })) {
                            ForEach(1...6, id: \.self) { Text("\($0)").tag($0) }
                        }
                    } footer: {
                        let held = DownloadManager.shared.heldForSpace.count
                        if held > 0 {
                            Text("\(held) download\(held == 1 ? " is" : "s are") waiting: the space limit is reached. Delete downloads or raise the limit.")
                                .foregroundStyle(.orange)
                        } else {
                            Text("Extra downloads wait their turn, paused where they got to. Downloads that would go over the maximum space wait until there's room.")
                        }
                    }

                    let monitored = MonitoredSource.all
                    if !monitored.isEmpty {
                        Section {
                            ForEach(monitored) { m in
                                NavigationLink(value: m.item) { MonitoredSourceRow(m) }
                                    .swipeActions {
                                        Button("Stop", role: .destructive) { m.stop() }
                                    }
                                    .contextMenu {
                                        Button {
                                            if case .playlist = m { editingPlaylist = m.item } else { editingShow = m.item }
                                        } label: { Label("Download Settings", systemImage: "slider.horizontal.3") }
                                        Button { Task { await dl.applyRules() } } label: { Label("Check Now", systemImage: "arrow.clockwise") }
                                        Button(role: .destructive) { m.stop() } label: { Label("Stop Syncing", systemImage: "xmark.circle") }
                                    }
                            }
                        } header: {
                            Text("Monitored")
                        } footer: {
                            VStack(alignment: .leading, spacing: 6) {
                                MonitoredHeader()
                                Text("New episodes and playlist items download automatically. Stopping keeps what's already downloaded.")
                            }
                        }
                    }

                    if !dl.activeDownloads.isEmpty {
                        Section {
                            ForEach(dl.activeDownloads) { r in DownloadRow(record: r) }
                        } header: {
                            HStack {
                                Text(dl.allPaused ? "Downloads Paused" : "Downloading")
                                Spacer()
                                Button(dl.allPaused ? "Resume All" : "Pause All") {
                                    dl.allPaused ? dl.resumeAll() : dl.pauseAll()
                                }
                                .font(.footnote.weight(.semibold))
                                .textCase(nil)
                            }
                        }
                    }
                    let failed = dl.failedDownloads
                    if !failed.isEmpty {
                        Section {
                            ForEach(failed) { r in DownloadRow(record: r) }
                        } header: {
                            FailedDownloadsHeader()
                        } footer: {
                            Text("Server and network problems are retried automatically up to \(DownloadManager.maxRetries) times first.")
                        }
                    }
                    if !shows.isEmpty {
                        Section("TV Shows") {
                            ForEach(shows) { s in
                                NavigationLink {
                                    SeriesDownloadsView(series: s).background(CineraBackground())
                                } label: {
                                    SeriesDownloadRow(series: s)
                                }
                            }
                            .onDelete { idx in idx.map { shows[$0].id }.forEach(dl.deleteSeries) }
                        }
                    }
                    let done = movies.filter { r in
                        if case .failed = r.state { return false }
                        return !r.state.isActive
                    }
                    if !done.isEmpty {
                        Section("Films") {
                            ForEach(done) { r in DownloadRow(record: r) }
                                .onDelete { idx in idx.map { done[$0].id }.forEach(dl.delete) }
                        }
                    }

                    MacShareSection()
                }
                .scrollContentBackground(.hidden)
        }
        .navigationTitle("Downloads")
        .sheet(item: $editingPlaylist) { p in
            PlaylistDownloadSheet(playlist: p) { editingPlaylist = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { paywall = true } }
        }
        .sheet(isPresented: $paywall) { PaywallView() }
        .sheet(item: $editingShow) { s in ShowSyncSettingsSheet(series: s) }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                DownloadSettingsView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } }
            }
        }
        .toolbar {
            if dl.allPaused || !dl.activeDownloads.isEmpty {
                Button {
                    dl.allPaused ? dl.resumeAll() : dl.pauseAll()
                } label: {
                    Image(systemName: dl.allPaused ? "play.circle" : "pause.circle")
                }
                .accessibilityLabel(dl.allPaused ? "Resume Downloads" : "Pause Downloads")
            }
            if !dl.records.isEmpty {
                Menu {
                    Button("Remove Watched", systemImage: "eye.slash") { dl.deleteWatched() }
                    Button("Remove All Downloads", systemImage: "trash", role: .destructive) { dl.deleteAll() }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
    }
}

struct StorageSummary: View {
    var body: some View {
        let used = DownloadManager.shared.totalBytes
        let free = DownloadManager.availableBytes ?? 0
        let total = max(Double(used + free), 1)
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.cineraSurface)
                    Capsule().fill(Color.cineraAccent).frame(width: max(g.size.width * Double(used) / total, 6))
                }
            }
            .frame(height: 8)
            HStack {
                Text("Cinera \(used.byteString)").foregroundStyle(Color.cineraAccent)
                Spacer()
                Text("\(free.byteString) available").foregroundStyle(.secondary)
            }
            .font(.caption.weight(.medium))
        }
    }
}

struct DownloadRow: View {
    let record: DownloadRecord
    @Environment(PlayerPresenter.self) private var presenter

    var body: some View {
        // Opens the show (or film) page; play from there or with the swipe action.
        // An episode opens its show's page with the episode's panel open.
        NavigationLink(value: record.item) {
            HStack(spacing: 14) {
                ArtworkImage(record.item.isEpisode ? record.item.episodeStillURL(width: 400) : record.item.imageURL(.primary, width: 300),
                             maxPixel: 400)
                    .spoilerBlur(record.item)
                    .frame(width: record.item.isEpisode ? 112 : 56, height: record.item.isEpisode ? 63 : 84)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(Fmt.title(record.item)).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if let s = Fmt.subtitle(record.item), !s.isEmpty {
                        Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    status
                }
                Spacer()
                DownloadStateIcon(record.id)
            }
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .leading) {
            if record.isComplete {
                Button { presenter.play(record.item) } label: { Label("Play", systemImage: "play.fill") }.tint(Color.cineraAccent)
            }
        }
        .contextMenu {
            if record.isComplete {
                Button { presenter.play(record.item) } label: { Label("Play", systemImage: "play.fill") }
            }
        }
        .swipeActions {
            Button(role: .destructive) { DownloadManager.shared.delete(record.id) } label: { Label("Delete", systemImage: "trash") }
            if case .failed = record.state {
                Button { DownloadManager.shared.retry(record.id) } label: { Label("Retry", systemImage: "arrow.clockwise") }.tint(.blue)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch record.state {
        case .downloading where record.waitingForNetwork == true:
            Text("Waiting for a network…").font(.caption2).foregroundStyle(.orange)
        case .downloading where record.bytesWritten == 0:
            Text("Starting… the server may be converting it").font(.caption2).foregroundStyle(.secondary)
        case .downloading:
            Text("\(record.bytesWritten.byteString) of ~\(record.bytesExpected.byteString)")
                .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
        case .completed:
            Text([record.quality.shortLabel, record.bytesWritten.byteString, record.item.isPlayed ? "Watched" : nil]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.caption2).foregroundStyle(.secondary)
        case .failed(let m):
            Text(m).font(.caption2).foregroundStyle(.red).lineLimit(2)
        case .queued:
            if let retry = DownloadStatusText.retrying(record) {
                Text(retry).font(.caption2).foregroundStyle(.orange).lineLimit(2)
            } else {
                Text("Waiting…").font(.caption2).foregroundStyle(.secondary)
            }
        case .preparing: Text("Preparing…").font(.caption2).foregroundStyle(.secondary)
        case .paused: Text("Paused").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct SeriesDownloadRow: View {
    let series: BaseItem
    var body: some View {
        let dl = DownloadManager.shared
        let eps = dl.episodes(forSeries: series.id)
        let bytes = eps.reduce(Int64(0)) { $0 + $1.bytesWritten }
        HStack(spacing: 14) {
            ArtworkImage(series.imageURL(.primary, width: 300), placeholderIcon: "tv", maxPixel: 300)
                .frame(width: 56, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(series.displayName).font(.subheadline.weight(.semibold))
                Text("\(eps.filter(\.isComplete).count) episodes · \(bytes.byteString)")
                    .font(.caption).foregroundStyle(.secondary)
                if let rule = dl.rules[series.id] {
                    Label(rule.summary, systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption2).foregroundStyle(Color.cineraAccent)
                }
            }
        }
    }
}

struct SeriesDownloadsView: View {
    let series: BaseItem
    private var dl: DownloadManager { DownloadManager.shared }

    var body: some View {
        let eps = dl.episodes(forSeries: series.id)
        let seasons = Dictionary(grouping: eps) { $0.item.parentIndexNumber ?? 0 }.sorted { $0.key < $1.key }
        List {
            if let rule = dl.rules[series.id] {
                Section("Smart Sync") {
                    Label(rule.summary, systemImage: "arrow.triangle.2.circlepath")
                    Button("Stop Smart Sync", role: .destructive) { dl.removeRule(seriesId: series.id) }
                }
            }
            ForEach(seasons, id: \.key) { season, records in
                Section(records.first?.item.seasonName ?? "Season \(season)") {
                    ForEach(records) { DownloadRow(record: $0) }
                        .onDelete { idx in idx.map { records[$0].id }.forEach(dl.delete) }
                }
            }
            Section {
                NavigationLink(value: series) { Label("Go to Show", systemImage: "tv") }
                Button("Remove All Episodes", role: .destructive) { dl.deleteSeries(series.id) }
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(series.displayName)
    }
}

/// Titles downloaded on your Mac, streamed from it over the local network
/// (Pro). Works without the Jellyfin server.
struct MacShareSection: View {
    @Environment(PlayerPresenter.self) private var presenter
    @State private var showPaywall = false
    @State private var enteringCode = false
    @State private var codeInput = ""

    var body: some View {
        let share = ShareClient.shared
        Section {
            if !ProStore.shared.isPro {
                Button { showPaywall = true } label: {
                    HStack {
                        Label("Watch downloads from your Mac", systemImage: "desktopcomputer")
                        ProBadge()
                    }
                }
            } else {
                switch share.state {
                case .idle, .searching:
                    Label("Looking for Cinera on your Mac…", systemImage: "desktopcomputer").foregroundStyle(.secondary)
                case .needsKey(let name):
                    Label(MediaShare.hasEnteredCode ? "Found \(name), but the pairing code didn't work. Check it in Cinera's Settings on the Mac."
                          : "Found \(name). Waiting for iCloud to pair your devices…", systemImage: "icloud").foregroundStyle(.secondary)
                case .failed(let e):
                    Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                case .connected:
                    let titles = (share.library?.titles ?? []).map(\.item).filter { !DownloadManager.shared.isDownloaded($0.id) }
                    if titles.isEmpty {
                        Text("Everything on your Mac is already on this device.").foregroundStyle(.secondary)
                    }
                    ForEach(titles.filter { !$0.isEpisode }) { item in
                        Button { presenter.play(item) } label: { SharedRow(item: item) }.buttonStyle(.plain)
                    }
                    let shows = Dictionary(grouping: titles.filter(\.isEpisode)) { $0.seriesId ?? "" }
                    ForEach(shows.keys.sorted(), id: \.self) { sid in
                        NavigationLink(value: OfflineCatalog.container(sid) ?? BaseItem(id: sid, name: shows[sid]?.first?.seriesName, type: .series)) {
                            HStack(spacing: 14) {
                                ArtworkImage(OfflineCatalog.container(sid)?.imageURL(.primary, width: 300), placeholderIcon: "tv", maxPixel: 300)
                                    .frame(width: 44, height: 66).clipShape(RoundedRectangle(cornerRadius: 6))
                                VStack(alignment: .leading) {
                                    Text(shows[sid]?.first?.seriesName ?? "Show").font(.subheadline.weight(.semibold))
                                    Text("\(shows[sid]?.count ?? 0) episodes").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        } header: {
            HStack {
                Text(share.isConnected ? "On \(share.macName ?? "Your Mac")" : "Your Mac")
                Spacer()
                if share.isConnected { Button("Refresh") { Task { await share.refresh() } }.font(.caption) }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Films and episodes downloaded in Cinera on your Mac play straight from it when you're on the same network, even in Offline Mode. Needs Cinera Pro.")
                Text("Devices on the same Apple Account as the Mac pair automatically. On a family member's device, enter the Mac's pairing code from Cinera Settings › Downloads.")
                if ProStore.shared.isPro {
                    Button(MediaShare.hasEnteredCode ? "Change Pairing Code…" : "Enter Pairing Code…") { enteringCode = true }
                        .font(.footnote.weight(.semibold))
                }
            }
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .alert("Pairing Code", isPresented: $enteringCode) {
            TextField("ABCD-EFGH", text: $codeInput)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
            Button("Pair") {
                MediaShare.enterPairingCode(codeInput)
                codeInput = ""
                ShareClient.shared.stop(); ShareClient.shared.start()
            }
            if MediaShare.hasEnteredCode {
                Button("Use iCloud Instead", role: .destructive) {
                    MediaShare.enterPairingCode("")
                    ShareClient.shared.stop(); ShareClient.shared.start()
                }
            }
            Button("Cancel", role: .cancel) { codeInput = "" }
        } message: {
            Text("Find it on the Mac in Cinera › Settings › Downloads.")
        }
        .onAppear { share.start() }
        .onChange(of: ProStore.shared.isPro) { _, pro in if pro { share.start() } else { share.stop(forget: true) } }
    }
}

private struct SharedRow: View {
    let item: BaseItem
    var body: some View {
        HStack(spacing: 14) {
            ArtworkImage(item.imageURL(.primary, width: 300), placeholderIcon: "film", maxPixel: 300)
                .frame(width: 44, height: 66).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(Fmt.title(item)).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(Fmt.subtitle(item) ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: "play.circle").foregroundStyle(Color.cineraAccent)
        }
        .contentShape(Rectangle())
    }
}

/// A show's download settings from the Downloads page (loads its seasons first).
struct ShowSyncSettingsSheet: View {
    let series: BaseItem
    @State private var seasons: [BaseItem]?

    var body: some View {
        Group {
            if let seasons {
                SyncSheet(series: series, seasons: seasons, config: SyncSheetConfig(preselectedSeasons: []))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { seasons = (try? await Session.shared.client?.seasons(seriesId: series.id)) ?? [] }
    }
}
