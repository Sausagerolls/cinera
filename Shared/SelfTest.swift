#if DEBUG
import AppIntents
import CineraCore
import Foundation

/// Debug-only checks run in the separate test copy against a demo server
/// (`-selfTest YES`). Results go to the debug log as "[SelfTest]" lines.
@MainActor
enum SelfTest {
    static func run() async {
        log("start")
        guard let client = Session.shared.client else { log("FAIL not signed in"); return }

        // Shortcuts: title search and suggestions.
        do {
            let found = try await TitleQuery().entities(matching: "the")
            log(found.isEmpty ? "FAIL search found nothing" : "PASS search \(found.count) titles, first \(found[0].name)")
            let suggested = try await TitleQuery().suggestedEntities()
            log("PASS suggestions \(suggested.count)")
        } catch { log("FAIL search \(error)") }

        // A show with episodes for the rest.
        var q = JellyfinClient.ItemQuery()
        q.types = [.series]
        q.recursive = true
        q.limit = 1
        guard let show = try? await client.items(q).items.first,
              let episode = try? await client.episodes(seriesId: show.id).first else { log("FAIL no show"); return }
        log("using show \(show.displayName), episode \(episode.id)")

        // Mark as Watched, then put it back.
        do {
            let was = (try await client.item(episode.id)).isPlayed
            var mark = MarkWatchedIntent()
            mark.title = TitleEntity(episode)
            mark.watched = !was
            _ = try await mark.perform()
            let now = (try await client.item(episode.id)).isPlayed
            log(now == !was ? "PASS mark watched=\(!was)" : "FAIL mark watched: server still \(now)")
            mark.watched = was
            _ = try await mark.perform()
            let back = (try await client.item(episode.id)).isPlayed
            log(back == was ? "PASS restored watched=\(was)" : "FAIL restore")
        } catch { log("FAIL mark watched \(error)") }

        // Pause, queue next episodes, check they're held, resume, remove.
        do {
            var pause = PauseDownloadsIntent()
            pause.paused = true
            _ = try await pause.perform()
            log(DownloadManager.shared.allPaused ? "PASS pause downloads" : "FAIL pause downloads")

            var dl = DownloadNextEpisodesIntent()
            dl.show = TitleEntity(show)
            dl.count = 2
            _ = try await dl.perform()
            let queued = DownloadManager.shared.episodes(forSeries: show.id)
            let running = queued.filter { $0.state == .downloading }
            log(queued.isEmpty ? "INFO download queued nothing (all watched?)"
                : "PASS download queued \(queued.count), running while paused \(running.count)")
            DownloadManager.shared.deleteSeries(show.id)
            log(DownloadManager.shared.episodes(forSeries: show.id).isEmpty ? "PASS downloads removed" : "FAIL downloads left")

            pause.paused = false
            _ = try await pause.perform()
            log(!DownloadManager.shared.allPaused ? "PASS resume downloads" : "FAIL resume downloads")
        } catch { log("FAIL downloads \(error)") }

        // Sync Downloads: Pro only.
        do {
            _ = try await SyncDownloadsIntent().perform()
            log("PASS sync ran (Pro=\(ProStore.shared.isPro))")
        } catch {
            log(ProStore.shared.isPro ? "FAIL sync \(error)" : "PASS sync refused without Pro")
        }

        // Next episode resolves (doesn't open the player here).
        let next = try? await client.nextUp(seriesId: show.id, limit: 1)
        log("INFO next up for show: \(next?.first?.displayName ?? "none")")

        // Subtitles: search and upload on a server account without permission.
        do {
            _ = try await client.searchSubtitles(itemId: episode.id, language: "eng")
            log("PASS subtitle search allowed")
        } catch JellyfinError.http(let code) {
            log(code == 403 ? "PASS subtitle search refused (403) as expected for demo" : "FAIL subtitle search HTTP \(code)")
        } catch { log("FAIL subtitle search \(error)") }
        let sample = Data("1\n00:00:01,000 --> 00:00:03,000\nHello\n".utf8)
        switch await SubtitleUploads.shared.upload(itemId: episode.id, fileName: "test.srt", data: sample, format: "srt",
                                                   language: "eng", isForced: false, isHearingImpaired: false) {
        case .success: log("PASS subtitle upload accepted")
        case .failure(let e as SubtitleUploadError) where e == .notAllowed: log("PASS subtitle upload refused, not queued")
        case .failure(let e): log("FAIL subtitle upload \(e)")
        }
        log("pending uploads \(SubtitleUploads.shared.count)")
        log("done")
    }

    /// Playlists and history on the demo server (`-batchTest YES`).
    static func runBatch() async {
        log("batch start")
        guard let client = Session.shared.client else { log("FAIL not signed in"); return }
        var q = JellyfinClient.ItemQuery()
        q.types = [.movie]
        q.limit = 3
        let films = (try? await client.items(q).items) ?? []
        guard films.count == 3 else { log("FAIL need 3 films"); return }
        let store = PlaylistStore.shared
        let name = "Cinera test \(Int.random(in: 1000...9999))"
        guard let id = await store.create(named: name, with: [films[0]]) else { log("FAIL create \(store.lastError ?? "")"); return }
        log("PASS created \(name)")
        let playlist = BaseItem(id: id, name: name, type: .playlist)
        await store.add([films[1], films[2]], to: playlist)
        var items = (try? await client.playlistItems(id)) ?? []
        log(items.map(\.id) == films.map(\.id) ? "PASS added 2, order A B C" : "FAIL add: \(items.map(\.displayName))")
        if let c = items.last { await store.move(c, in: playlist, to: 0) }
        items = (try? await client.playlistItems(id)) ?? []
        log(items.first?.id == films[2].id ? "PASS moved C to top" : "FAIL move: \(items.map(\.displayName))")
        if let b = items.first(where: { $0.id == films[1].id }) { await store.remove([b], from: playlist) }
        items = (try? await client.playlistItems(id)) ?? []
        log(items.count == 2 && !items.contains { $0.id == films[1].id } ? "PASS removed B" : "FAIL remove: \(items.count)")
        await store.rename(playlist, to: name + " renamed")
        let renamed = (try? await client.item(id))?.name
        log(renamed == name + " renamed" ? "PASS renamed" : "FAIL rename: \(renamed ?? "-") \(store.lastError ?? "")")
        await store.delete(playlist)
        let gone = (try? await client.item(id)) == nil
        log(gone ? "PASS deleted" : "FAIL delete \(store.lastError ?? "")")

        do {
            let h = try await client.watchHistory()
            let ordered = zip(h, h.dropFirst()).allSatisfy { ($0.userData?.lastPlayedDate ?? .distantPast) >= ($1.userData?.lastPlayedDate ?? .distantPast) }
            log(h.isEmpty ? "INFO history empty on demo" : "PASS history \(h.count) titles, newest \(Fmt.title(h[0])), \(ordered ? "in order" : "OUT OF ORDER")")
        } catch { log("FAIL history \(error)") }

        await ServerAdmin.shared.checkAdmin()
        log("INFO demo admin = \(ServerAdmin.shared.isAdmin) (expected false)")
        log("batch done")
    }

    /// Downloads that fail (`-retryTest <itemId>` against the test server
    /// answering 503 then 403).
    static func runRetry(_ id: String) async {
        log("retry start")
        let dl = DownloadManager.shared
        guard let client = Session.shared.client, let item = try? await client.item(id) else { log("FAIL no item"); return }
        dl.download(item, quality: .original)
        var seen: [String] = []
        for _ in 0..<40 {
            try? await Task.sleep(for: .seconds(1))
            guard let r = dl.record(for: id) else { break }
            let line: String
            if case .failed(let m) = r.state { line = "failed: \(m)" }
            else if let s = DownloadStatusText.retrying(r) { line = s }
            else { line = "\(r.state)" }
            if seen.last != line { seen.append(line); log("state \(line)") }
            if case .failed = r.state { break }
        }
        log(dl.failedDownloads.count == 1 ? "PASS failed after retries with reason" : "FAIL not failed")
        if UserDefaults.standard.bool(forKey: "retryKeep") { log("retry done (kept)"); return }
        dl.retryAllFailed()
        try? await Task.sleep(for: .seconds(1))
        if let r = dl.record(for: id) { log("after Retry All: \(r.state) retries reset=\(r.retryCount == nil)") }
        dl.delete(id)
        log("retry done")
    }

    /// Reconnecting: the newest of the offline change and the server's wins
    /// (`-watchQueueTest <itemId>`).
    static func runWatchQueue(_ id: String) async {
        log("watchq start")
        guard let client = Session.shared.client, let before = try? await client.item(id).userData else { log("FAIL no item"); return }
        let beforePos = TimeInterval(before.playbackPositionTicks ?? 0) / 10_000_000
        log("server before: played=\(before.played ?? false) pos=\(Int(beforePos))s date=\(before.lastPlayedDate.map { "\($0)" } ?? "-")")
        // An old offline change: the server's newer state should win.
        await OfflineProgressQueue.shared.record(itemId: id, position: 11, played: false, date: Date(timeIntervalSince1970: 1_600_000_000))
        await OfflineProgressQueue.shared.flush()
        let after1 = try? await client.item(id).userData
        let p1 = TimeInterval(after1?.playbackPositionTicks ?? 0) / 10_000_000
        log(Int(p1) != 11 ? "PASS older offline change ignored (server kept \(Int(p1))s)" : "FAIL server overwritten by older change")
        // A newer offline change: it should reach the server.
        await OfflineProgressQueue.shared.record(itemId: id, position: 123, played: false, date: Date())
        await OfflineProgressQueue.shared.flush()
        let after2 = try? await client.item(id).userData
        let p2 = TimeInterval(after2?.playbackPositionTicks ?? 0) / 10_000_000
        log(Int(p2) == 123 ? "PASS newer offline change sent (server now 123s)" : "FAIL server at \(Int(p2))s")
        // Put the demo server back.
        try? await client.updatePosition(id, ticks: (before.played ?? false) ? 0 : Int64(beforePos * 10_000_000), played: before.played ?? false, at: Date())
        log("watchq done")
    }

    /// Handoff: find the test device's playback and take it over (`-handoffTest YES`).
    static func runHandoff() async {
        log("handoff start")
        for _ in 0..<12 {
            await PlaybackHandoff.shared.refresh()
            if PlaybackHandoff.shared.elsewhere.contains(where: { $0.deviceName == "TestB" }) { break }
            try? await Task.sleep(for: .seconds(2))
        }
        let others = PlaybackHandoff.shared.elsewhere
        log("elsewhere: \(others.map { "\($0.deviceName ?? "-"): \($0.nowPlayingItem?.displayName ?? "-") at \(Int(PlaybackHandoff.shared.position(of: $0)))s" })")
        guard let b = others.first(where: { $0.deviceName == "TestB" }) else { log("FAIL TestB not listed"); return }
        if let r = await PlaybackHandoff.shared.takeOver(b) {
            log("PASS took over \(r.item.displayName) from \(Int(r.start))s")
        } else { log("FAIL take over") }
        log("handoff done")
    }

    /// Playlists holding songs (`-audioTest YES`).
    static func runAudio() async {
        log("audio start")
        guard let client = Session.shared.client else { return }
        var q = JellyfinClient.ItemQuery()
        q.types = [.movie]; q.limit = 1
        var a = JellyfinClient.ItemQuery()
        a.types = [.audio]; a.limit = 2
        guard let film = try? await client.items(q).items.first,
              let songs = try? await client.items(a).items, songs.count == 2 else { log("FAIL no film or songs on server"); return }
        log("songs: \(songs.map { "\($0.displayName) type=\($0.type.map { "\($0)" } ?? "-") media=\($0.mediaType ?? "-") audio=\($0.isAudio)" })")
        let store = PlaylistStore.shared
        guard let mixed = await store.create(named: "Cinera mixed test", with: [film, songs[0]]),
              let music = try? await client.createPlaylist(named: "Cinera music test", ids: [songs[1].id], mediaType: "Audio") else { log("FAIL create"); return }
        let items = (try? await client.playlistItems(mixed)) ?? []
        log(items.contains { $0.isAudio } && items.contains { $0.isPlayable } ? "PASS mixed: \(PlaylistSummary.text(items))" : "FAIL mixed \(items.map { "\($0.displayName):\($0.isAudio)" })")
        let lists = (try? await client.playlists()) ?? []
        log(lists.contains { $0.id == mixed } ? "PASS mixed playlist listed (media=\(lists.first { $0.id == mixed }?.mediaType ?? "-"))" : "FAIL mixed hidden")
        log(!lists.contains { $0.id == music } ? "PASS music-only playlist hidden" : "FAIL music-only shown (media=\(lists.first { $0.id == music }?.mediaType ?? "-"))")
        let queue = items.filter(\.isPlayable)
        log(queue.count == 1 && queue[0].id == film.id ? "PASS play queue skips the song" : "FAIL queue \(queue.count)")
        await store.delete(BaseItem(id: mixed, name: "", type: .playlist))
        await store.delete(BaseItem(id: music, name: "", type: .playlist))
        log("audio done")
    }

    /// Subtitles kept with a real download (`-subsTest <itemId>`).
    static func runSubtitles(_ id: String) async {
        log("subs start")
        let dl = DownloadManager.shared
        guard let client = Session.shared.client, let item = try? await client.item(id) else { log("FAIL no item"); return }
        dl.download(item, quality: .original)
        for _ in 0..<300 where !dl.isDownloaded(id) {
            try? await Task.sleep(for: .seconds(2))
            if case .failed(let why) = dl.state(for: id) { log("FAIL download \(why)"); return }
        }
        guard dl.isDownloaded(id) else { log("FAIL download didn't finish"); return }
        log("PASS downloaded \(dl.record(for: id)?.bytesWritten.byteString ?? "")")
        let before = dl.localSubtitles(for: id).count
        let srt = Data("1\n00:00:01,000 --> 00:00:04,000\nTest subtitle\n\n2\n00:00:05,000 --> 00:00:08,000\nSecond line\n".utf8)
        dl.addSubtitle(id, data: srt, streamIndex: -1000, label: "English (test)", language: "eng", isForced: false, fileExtension: "srt")
        let subs = dl.localSubtitles(for: id)
        log(subs.count == before + 1 ? "PASS subtitle saved with download (\(subs.count) total)" : "FAIL subtitle not saved")
        if let added = subs.first(where: { $0.streamIndex == -1000 }), let url = added.url,
           let text = try? String(contentsOf: url, encoding: .utf8) {
            let doc = SubtitleDocument.parse(text)
            log(doc.cues.count == 2 ? "PASS offline file reads back, \(doc.cues.count) cues, \"\(doc.text(at: 2) ?? "")\"" : "FAIL parse")
        } else { log("FAIL file missing") }
        // Survives a reload of the downloads list (what offline launches use).
        log(dl.record(for: id)?.subtitles.contains { $0.streamIndex == -1000 } == true ? "PASS stored in record" : "FAIL not in record")
        dl.delete(id)
        log("subs done")
    }

    /// Live TV against the local test server (`-liveTest YES`).
    static func runLive() async {
        log("live start")
        let store = LiveTVStore.shared
        await store.checkAvailability()
        log(store.isAvailable ? "PASS live available" : "FAIL live not available")
        await store.load(force: true)
        log(store.channels.count == 3 ? "PASS channels 3" : "FAIL channels \(store.channels.count)")
        let programmes = store.guide.values.reduce(0) { $0 + $1.count }
        log(programmes > 0 ? "PASS guide \(programmes) programmes" : "FAIL guide empty")
        guard let ch = store.channels.first else { return }
        let nn = store.nowAndNext(ch)
        log("now \(nn.now?.displayName ?? "-") next \(nn.next?.displayName ?? "-") progress \(nn.now?.programProgress.map { String(format: "%.2f", $0) } ?? "-")")
        log(store.recordings.isEmpty ? "FAIL no recordings" : "PASS recordings \(store.recordings.count)")
        if let next = nn.next {
            do {
                try await store.record(next)
                log(store.isScheduled(next) && store.timers.count == 1 ? "PASS record scheduled" : "FAIL record: timers \(store.timers.count)")
                try await store.cancelRecording(of: next)
                log(store.timers.isEmpty ? "PASS record cancelled" : "FAIL cancel: timers \(store.timers.count)")
            } catch { log("FAIL record \(error)") }
        }
        // Series recording.
        if let series = store.guide.values.joined().first(where: { store.isSeries($0) && ($0.startDate ?? .distantPast) > Date() }) {
            do {
                try await store.recordSeries(series)
                log(store.seriesTimers.count == 1 ? "PASS series rule created for \(series.displayName)" : "FAIL series: \(store.seriesTimers.count)")
                let marked = store.guide.values.joined().filter { $0.seriesTimerId != nil }.count
                log(marked > 0 ? "PASS \(marked) programmes marked for the series" : "FAIL no programmes marked")
                if let st = store.seriesTimers.first { try await store.cancel(st) }
                log(store.seriesTimers.isEmpty ? "PASS series rule cancelled" : "FAIL cancel series")
            } catch { log("FAIL series \(error)") }
        } else { log("FAIL no series programme in guide") }

        // Admin dashboard (the test server says this user is an admin).
        let admin = ServerAdmin.shared
        await admin.checkAdmin()
        log(admin.isAdmin ? "PASS admin detected" : "FAIL admin not detected")
        await admin.load()
        log("admin: sessions \(admin.sessions.count) watching \(admin.watching.count) tasks \(admin.tasks.count) activity \(admin.activity.count) server \(admin.info?.serverName ?? "-")")
        if let s = admin.watching.first { await admin.control(s, "Pause"); log(admin.message == nil ? "PASS pause sent" : "FAIL pause \(admin.message!)") }
        await admin.scanLibraries()
        log(admin.message == nil ? "PASS scan started" : "FAIL scan \(admin.message!)")
        if let t = admin.tasks.first(where: { !$0.isRunning && $0.key != "RefreshLibrary" }) { await admin.toggle(t); log(admin.message == nil ? "PASS task \(t.name) started" : "FAIL task") }
        log("live done")
    }

    private static func log(_ s: String) { DebugLog.write("[SelfTest] \(s)") }
}
#endif
