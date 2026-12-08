import SwiftUI

/// Sidebar widget: what's downloading now, with overall progress, speed and
/// a pause button; failures with Retry All. Tap to open Downloads.
public struct SidebarDownloadWidget: View {
    let open: () -> Void
    private var dl: DownloadManager { DownloadManager.shared }

    public init(open: @escaping () -> Void) { self.open = open }

    public var body: some View {
        let active = dl.activeDownloads
        let failed = dl.failedDownloads
        let current = active.first { $0.state == .downloading } ?? active.first
        let bytes = active.reduce(Int64(0)) { $0 + max($1.bytesWritten, 0) }
        let expected = active.reduce(Int64(0)) { $0 + max($1.bytesExpected, 0) }
        let overall = expected > 0 ? Double(bytes) / Double(expected) : (current?.progress ?? 0)
        return Button(action: open) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle").foregroundStyle(Color.cineraAccent)
                    Text(active.isEmpty ? "Downloads" : "Downloading \(active.count)")
                        .font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                    if !active.isEmpty {
                        Button { dl.allPaused ? dl.resumeAll() : dl.pauseAll() } label: {
                            Image(systemName: dl.allPaused ? "play.fill" : "pause.fill").font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(dl.allPaused ? "Resume downloads" : "Pause downloads")
                    }
                }
                if let current {
                    Text(Fmt.title(current.item)).font(.caption).lineLimit(1)
                    ProgressView(value: min(max(overall, 0), 1)).tint(Color.cineraAccent)
                    Text(status(active.count)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                } else if failed.isEmpty {
                    Text("Nothing downloading").font(.caption).foregroundStyle(.secondary)
                }
                if !failed.isEmpty {
                    HStack {
                        Label("\(failed.count) failed", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2).foregroundStyle(.orange)
                        Spacer(minLength: 0)
                        Button("Retry All") { dl.retryAllFailed() }
                            .font(.caption2.weight(.semibold))
                            .buttonStyle(.borderless)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.cineraSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 4)
    }

    private func status(_ count: Int) -> String {
        if dl.allPaused { return "Paused" }
        let speed = dl.currentSpeed > 0 ? Int64(dl.currentSpeed).byteString + "/s" : "Waiting"
        return count > 1 ? "\(speed) \u{00B7} \(count - 1) more queued" : speed
    }
}

/// Sidebar widget: space used by downloads and free on this device.
public struct SidebarStorageWidget: View {
    let open: () -> Void
    private var dl: DownloadManager { DownloadManager.shared }

    public init(open: @escaping () -> Void) { self.open = open }

    public var body: some View {
        let used = dl.totalBytes
        let free = DownloadManager.availableBytes ?? 0
        let limit = dl.storageLimitGB > 0 ? Int64(dl.storageLimitGB) * 1_000_000_000 : nil
        let capacity = Double(limit ?? (used + free))
        let fraction = min(Double(used) / max(capacity, 1), 1)
        return Button(action: open) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "internaldrive").foregroundStyle(Color.cineraAccent)
                    Text("Storage").font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                    Text(used > 0 ? used.byteString : "None").font(.caption.monospacedDigit()).foregroundStyle(Color.cineraAccent)
                }
                ProgressView(value: fraction).tint(Color.cineraAccent)
                Text(limit.map { "of \($0.byteString) allowed" } ?? "\(free.byteString) free")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.cineraSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 4)
    }
}

// MARK: Shared look

private struct WidgetCard<Content: View>: View {
    let title: String
    let icon: String
    var open: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let open {
                Button(action: open) { header(chevron: true).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
            } else {
                header(chevron: false)
            }
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cineraSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.vertical, 4)
    }

    private func header(chevron: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(Color.cineraAccent)
            Text(title).font(.caption.weight(.semibold))
            Spacer(minLength: 0)
            if chevron { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
        }
    }
}

@MainActor private func playNow(_ item: BaseItem, from start: TimeInterval? = nil) {
    DeepLink.shared.pendingPlayStart = start
    DeepLink.shared.pendingPlay = item
}

/// A small artwork-and-text row that plays on tap.
private struct WidgetPlayRow: View {
    let item: BaseItem
    let line2: String?
    var progress: Double?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ArtworkImage(item.isEpisode ? item.episodeStillURL(width: 200) : (item.imageURL(.thumb, width: 200) ?? item.imageURL(.backdrop, width: 200) ?? item.imageURL(.primary, width: 200)),
                             placeholderIcon: "play.rectangle", maxPixel: 200)
                    .spoilerBlur(item)
                    .frame(width: 56, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay { Image(systemName: "play.fill").font(.caption2).foregroundStyle(.white).shadow(radius: 2) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(Fmt.title(item)).font(.caption).lineLimit(1)
                    if let line2 { Text(line2).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                    if let progress { ProgressView(value: min(max(progress, 0), 1)).tint(Color.cineraAccent).controlSize(.mini) }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(Fmt.title(item))")
    }
}

// MARK: Watching elsewhere

/// Sidebar widget: what you're playing on your other devices. Tap to carry
/// on here; it stops there.
public struct SidebarElsewhereWidget: View {
    private var handoff: PlaybackHandoff { PlaybackHandoff.shared }
    public init() {}

    public var body: some View {
        WidgetCard(title: "On Other Devices", icon: "rectangle.on.rectangle") {
            if handoff.elsewhere.isEmpty {
                Text(Connectivity.shared.isOffline ? "Offline" : "Nothing playing elsewhere")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(handoff.elsewhere.prefix(3)) { s in
                if let item = s.nowPlayingItem {
                    let total = TimeInterval(item.runTimeTicks ?? 0) / 10_000_000
                    WidgetPlayRow(item: item,
                                  line2: (s.playState?.isPaused == true ? "Paused on " : "") + (s.deviceName ?? "Another device"),
                                  progress: total > 0 ? handoff.position(of: s) / total : nil) {
                        Task { if let r = await handoff.takeOver(s) { playNow(r.item, from: r.start) } }
                    }
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await handoff.refresh()
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }
}

// MARK: Up next

/// Sidebar widget: the next thing to watch (resume first, then next episodes).
public struct SidebarUpNextWidget: View {
    private var library: LibraryStore { LibraryStore.shared }
    public init() {}

    public var body: some View {
        let items = Array((library.continueWatching + library.nextUp.filter { n in !library.continueWatching.contains { $0.id == n.id } }).prefix(2))
        WidgetCard(title: "Up Next", icon: "play.circle") {
            if items.isEmpty {
                Text(Connectivity.shared.isOffline ? "Offline" : "Nothing in progress")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                WidgetPlayRow(item: item,
                              line2: item.progress != nil ? Fmt.remaining(item) : Fmt.subtitle(item),
                              progress: item.progress) { playNow(item) }
            }
        }
    }
}

// MARK: Live TV

/// Sidebar widget: what's on now on the first few channels.
public struct SidebarLiveTVWidget: View {
    let open: () -> Void
    private var live: LiveTVStore { LiveTVStore.shared }
    public init(open: @escaping () -> Void) { self.open = open }

    public var body: some View {
        WidgetCard(title: "On Now", icon: "dot.radiowaves.left.and.right", open: open) {
            if live.channels.isEmpty {
                Text(live.isLoading ? "Loading\u{2026}" : "No channels").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(live.channels.prefix(3)) { ch in
                let now = live.nowAndNext(ch).now ?? ch.currentProgram
                Button { playNow(ch.item) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(ch.item.displayName).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "play.fill").font(.caption2).foregroundStyle(Color.cineraAccent)
                        }
                        Text(now?.name ?? "No guide information").font(.caption).lineLimit(1)
                        if let p = now.flatMap(Self.progress) {
                            ProgressView(value: p).tint(Color.cineraAccent).controlSize(.mini)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Watch \(ch.item.displayName)")
            }
        }
        .task {
            if live.channels.isEmpty { await live.load() }
            // Programmes change on the hour and half hour: keep it current.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                await live.load(force: true)
            }
        }
    }

    static func progress(_ p: BaseItem) -> Double? {
        guard let s = p.startDate, let e = p.endDate, e > s else { return nil }
        return min(max(Date().timeIntervalSince(s) / e.timeIntervalSince(s), 0), 1)
    }
}

// MARK: Server activity

/// Sidebar widget for administrators: who's watching and running tasks.
public struct SidebarServerWidget: View {
    let open: () -> Void
    private var admin: ServerAdmin { ServerAdmin.shared }
    public init(open: @escaping () -> Void) { self.open = open }

    public var body: some View {
        let watching = admin.watching
        let running = admin.tasks.filter(\.isRunning)
        WidgetCard(title: "Server", icon: "server.rack", open: open) {
            Text(watching.isEmpty ? "Nobody watching" : "\(watching.count) watching")
                .font(.caption.weight(.medium))
            ForEach(watching.prefix(3)) { s in
                Text("\(s.userName ?? "Someone") \u{00B7} \(s.nowPlayingItem.map(Fmt.title) ?? "")")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            ForEach(running.prefix(2)) { t in
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.name).font(.caption2).lineLimit(1)
                    ProgressView(value: (t.currentProgressPercentage ?? 0) / 100).tint(Color.cineraAccent).controlSize(.mini)
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await admin.load(light: true)
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }
}
