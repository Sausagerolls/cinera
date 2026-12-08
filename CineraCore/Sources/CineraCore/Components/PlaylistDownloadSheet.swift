import SwiftUI

/// Download a playlist: what to take (everything, unwatched, the next few),
/// quality, and (Pro) keeping it in sync and cycling out watched items.
public struct PlaylistDownloadSheet: View {
    let playlist: BaseItem
    let needPro: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var items: [BaseItem] = []
    @State private var loading = true
    @State private var scope: PlaylistSyncRule.Scope = .nextN
    @State private var nextCount = 5
    @State private var quality = DownloadManager.shared.defaultQuality
    @State private var keepSynced = false
    @State private var removeWatched = false
    @State private var busy = false
    @State private var error: String?

    private var dl: DownloadManager { DownloadManager.shared }
    private var pro: Bool { ProStore.shared.isPro }

    public init(playlist: BaseItem, needPro: @escaping () -> Void) {
        self.playlist = playlist
        self.needPro = needPro
    }

    private var rule: PlaylistSyncRule {
        PlaylistSyncRule(playlistId: playlist.id, name: playlist.displayName, scope: scope, limit: nextCount,
                         quality: quality, keepSynced: keepSynced && pro, removeWatched: removeWatched && pro)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("What to Download") {
                    ForEach(PlaylistSyncRule.Scope.allCases) { s in
                        Button { withAnimation(.snappy) { scope = s } } label: {
                            HStack(spacing: 14) {
                                Image(systemName: s.icon)
                                    .foregroundStyle(scope == s ? Color.cineraAccent : .secondary)
                                    .frame(width: 26)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(s.title).foregroundStyle(.primary)
                                    Text(count(for: s)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if scope == s {
                                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Color.cineraAccent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if scope == .nextN {
                        Stepper("Next \(nextCount) item\(nextCount == 1 ? "" : "s")", value: $nextCount, in: 1...50)
                    }
                }

                Section {
                    Picker("Quality", selection: $quality) {
                        ForEach(DownloadQuality.allCases) { Text($0.label).tag($0) }
                    }
                } footer: {
                    Text("Original keeps each file as it is when this device can play it. Otherwise your server converts it to MP4.")
                }

                Section {
                    proToggle("Keep in Sync", icon: "arrow.triangle.2.circlepath", value: $keepSynced)
                    proToggle("Remove When Watched", icon: "arrow.3.trianglepath", value: $removeWatched)
                } header: {
                    Text("Smart Sync")
                } footer: {
                    Text(footerText)
                }

                if let error {
                    Section { Text(error).foregroundStyle(.red).font(.footnote) }
                }
                if dl.playlistRules[playlist.id] != nil {
                    Section {
                        Button("Stop Syncing This Playlist", role: .destructive) {
                            dl.removePlaylistRule(playlist.id)
                            dismiss()
                        }
                    } footer: {
                        Text("Downloads already here stay until you delete them.")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Download \(playlist.displayName)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) { footer }
        }
        #if os(macOS)
        .frame(width: 460, height: 620)
        #endif
        .task { await load() }
        .onAppear {
            if let r = dl.playlistRules[playlist.id] {
                scope = r.scope
                nextCount = r.limit
                quality = r.quality
                keepSynced = r.keepSynced
                removeWatched = r.removeWatched
            }
        }
    }

    private var footerText: String {
        var parts: [String] = []
        parts.append(keepSynced
                     ? "Items added to this playlist later download automatically."
                     : "Keep in Sync downloads items added to this playlist later.")
        if scope == .nextN {
            parts.append(removeWatched
                         ? "Watched items are removed and the next ones download, so \(nextCount) are always ready."
                         : "Remove When Watched cycles through the playlist: watched items go and the next ones download.")
        } else {
            parts.append("Remove When Watched deletes items once you've watched them.")
        }
        return parts.joined(separator: " ")
    }

    private func proToggle(_ title: String, icon: String, value: Binding<Bool>) -> some View {
        Toggle(isOn: Binding(get: { value.wrappedValue && pro }, set: { v in
            if pro { value.wrappedValue = v } else { needPro() }
        })) {
            HStack {
                Label(title, systemImage: icon)
                if !pro { ProBadge() }
            }
        }
    }

    private func count(for s: PlaylistSyncRule.Scope) -> String {
        guard !loading else { return " " }
        var r = rule
        r.scope = s
        let n = r.wanted(from: items).count
        return "\(n) item\(n == 1 ? "" : "s")"
    }

    private var footer: some View {
        let wanted = rule.wanted(from: items)
        let new = wanted.filter { !dl.isDownloaded($0.id) }
        let bytes = new.reduce(Int64(0)) { $0 + quality.estimatedSize(for: $1) }
        let free = DownloadManager.availableBytes
        let skipped = items.filter(\.isAudio).count
        return VStack(spacing: 8) {
            if loading {
                ProgressView()
            } else {
                HStack {
                    Text("\(new.count) to download \u{00B7} ~\(bytes.byteString)")
                    Spacer()
                    if let free { Text("\(free.byteString) free").foregroundStyle(free < bytes ? .red : .secondary) }
                }
                .font(.footnote.weight(.medium))
                if skipped > 0 {
                    Text("\(skipped) song\(skipped == 1 ? "" : "s") in this playlist won't download.")
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            PrimaryButton(title: new.isEmpty && rule.isSaved ? "Save" : "Download", icon: "arrow.down",
                          busy: busy, disabled: loading || (new.isEmpty && !rule.isSaved && dl.playlistRules[playlist.id] == nil)) {
                Task { await start() }
            }
        }
        .padding(20)
        .background(.bar)
    }

    private func load() async {
        loading = true
        items = (try? await Session.shared.client?.playlistItems(playlist.id)) ?? []
        loading = false
    }

    private func start() async {
        busy = true
        defer { busy = false }
        do {
            try await dl.downloadPlaylist(rule)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
