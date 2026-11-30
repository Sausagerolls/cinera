import SwiftUI

/// Live TV: what's on now on each channel, recordings and scheduled
/// recordings. Shared by iPhone, iPad and Mac.
public struct LiveTVView: View {
    let play: (BaseItem) -> Void
    @State private var section: Page = UserDefaults.standard.string(forKey: "shotLivePage").flatMap(Page.init(rawValue:)) ?? .guide
    @State private var schedule: LiveChannel?
    @State private var program: BaseItem?
    @State private var message: String?
    private var store: LiveTVStore { LiveTVStore.shared }

    enum Page: String, CaseIterable, Identifiable {
        case now = "On Now", guide = "Guide", recordings = "Recordings", scheduled = "Scheduled"
        var id: String { rawValue }
    }

    public init(play: @escaping (BaseItem) -> Void) { self.play = play }

    public var body: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $section) {
                ForEach(Page.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 520)
            .padding(.horizontal)
            .padding(.vertical, 10)

            Group {
                switch section {
                case .now: guide
                case .guide:
                    if store.channels.isEmpty { guide } else {
                        GuideGrid(store: store, select: { program = $0 })
                    }
                case .recordings: recordings
                case .scheduled: scheduled
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            #if os(macOS)
            .padding(.horizontal, 24)
            #endif
        }
        .navigationTitle("Live TV")
        .task { await store.load() }
        .refreshable { await store.load(force: true) }
        .sheet(item: $schedule) { ch in
            ChannelScheduleView(channel: ch, play: { play($0); schedule = nil })
        }
        .sheet(item: $program) { p in
            ProgramSheet(program: p, play: { ch in play(ch); program = nil })
        }
        .alert("Live TV", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
    }

    // MARK: Guide

    @ViewBuilder
    private var guide: some View {
        if store.channels.isEmpty {
            if store.isLoading { ProgressView() } else {
                ContentUnavailableView("No Channels", systemImage: "tv.slash",
                                       description: Text(store.error ?? "Your server's Live TV has no channels this account can watch."))
            }
        } else {
            // Re-draws each minute so progress bars and "on now" stay current.
            TimelineView(.everyMinute) { _ in
                List(store.channels) { ch in
                    ChannelRow(channel: ch, nowNext: store.nowAndNext(ch))
                        .contentShape(Rectangle())
                        .onTapGesture { play(ch.item) }
                        .contextMenu { channelMenu(ch) }
                        .swipeActions(edge: .trailing) {
                            Button { schedule = ch } label: { Label("Schedule", systemImage: "calendar") }.tint(.blue)
                        }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    @ViewBuilder
    private func channelMenu(_ ch: LiveChannel) -> some View {
        Button { play(ch.item) } label: { Label("Watch", systemImage: "play.fill") }
        Button { schedule = ch } label: { Label("Schedule", systemImage: "calendar") }
        let nn = store.nowAndNext(ch)
        if let now = nn.now { recordButton(now, prefix: "Record Now On") }
        if let next = nn.next { recordButton(next, prefix: "Record Next") }
    }

    @ViewBuilder
    private func recordButton(_ p: BaseItem, prefix: String) -> some View {
        if store.isScheduled(p) {
            Button(role: .destructive) { Task { await cancel(p) } } label: {
                Label("Cancel Recording: \(p.displayName)", systemImage: "record.circle")
            }
        } else {
            Button { Task { await record(p) } } label: {
                Label("\(prefix): \(p.displayName)", systemImage: "record.circle")
            }
        }
    }

    private func record(_ p: BaseItem) async {
        do { try await store.record(p) } catch { message = "Couldn't schedule the recording: \(error.localizedDescription)" }
    }

    private func cancel(_ p: BaseItem) async {
        do { try await store.cancelRecording(of: p) } catch { message = "Couldn't cancel: \(error.localizedDescription)" }
    }

    // MARK: Recordings

    @ViewBuilder
    private var recordings: some View {
        if store.recordings.isEmpty {
            ContentUnavailableView("No Recordings", systemImage: "record.circle",
                                   description: Text("Programmes you record appear here."))
        } else {
            List(store.recordings) { r in
                Button { play(r) } label: {
                    HStack(spacing: 12) {
                        ArtworkImage(r.imageURL(.primary, width: 240), placeholderIcon: "record.circle", maxPixel: 240)
                            .frame(width: 96, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.displayName).font(.headline).lineLimit(1)
                            if let t = r.episodeTitle { Text(t).font(.subheadline).lineLimit(1) }
                            Text([r.channelName, r.startDate?.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " \u{00B7} "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    // MARK: Scheduled

    @ViewBuilder
    private var scheduled: some View {
        if store.timers.isEmpty && store.seriesTimers.isEmpty {
            ContentUnavailableView("Nothing Scheduled", systemImage: "calendar",
                                   description: Text("Record a programme from the guide: long-press a channel, or open its schedule."))
        } else {
            List {
                if !store.seriesTimers.isEmpty {
                    Section("Series") {
                        ForEach(store.seriesTimers) { st in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(st.name ?? "Series").font(.headline)
                                    Text([st.recordAnyChannel == true ? "Any channel" : st.channelName,
                                          st.recordNewOnly == true ? "New episodes only" : "All episodes"].compactMap { $0 }.joined(separator: " \u{00B7} "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    Task { do { try await store.cancel(st) } catch { message = "Couldn't cancel: \(error.localizedDescription)" } }
                                } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Stop recording this series")
                            }
                        }
                    }
                }
                Section(store.seriesTimers.isEmpty ? "" : "Upcoming") {
                ForEach(store.timers) { t in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.name ?? "Recording").font(.headline)
                        Text([t.channelName, t.startDate?.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " \u{00B7} "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if t.status == "InProgress" {
                        Label("Recording", systemImage: "record.circle.fill").foregroundStyle(.red).font(.caption.weight(.semibold))
                    }
                    Button(role: .destructive) {
                        Task {
                            do { try await store.cancel(t) } catch { message = "Couldn't cancel: \(error.localizedDescription)" }
                        }
                    } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Cancel recording")
                }
                }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }
}

/// Programme guide as a grid: channels down the side, time across.
struct GuideGrid: View {
    let store: LiveTVStore
    let select: (BaseItem) -> Void

    private let perMinute: CGFloat = 5          // one hour = 300 pt
    private let rowHeight: CGFloat = 64
    private let channelWidth: CGFloat = 110
    private let headerHeight: CGFloat = 28

    /// Starts on the half hour before now.
    private var start: Date {
        let now = Date()
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        var c = comps
        c.minute = (comps.minute ?? 0) < 30 ? 0 : 30
        return Calendar.current.date(from: c) ?? now
    }
    private var hours: Double { LiveTVStore.guideHours }
    private var width: CGFloat { CGFloat(hours * 60) * perMinute }

    private func x(_ d: Date) -> CGFloat { CGFloat(d.timeIntervalSince(start) / 60) * perMinute }

    var body: some View {
        TimelineView(.everyMinute) { _ in
            GeometryReader { geo in
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: headerHeight)
                        ForEach(store.channels) { ch in
                            VStack(spacing: 2) {
                                ArtworkImage(ch.item.imageURL(.primary, width: 160), contentMode: .fit, placeholderIcon: "tv", maxPixel: 160)
                                    .frame(width: 70, height: 30)
                                Text([ch.item.channelNumber, ch.item.displayName].compactMap { $0 }.joined(separator: " "))
                                    .font(.caption2.weight(.semibold)).lineLimit(1)
                            }
                            .frame(width: channelWidth, height: rowHeight)
                            .overlay(alignment: .bottom) { Divider() }
                        }
                    }
                    ScrollView(.horizontal) {
                        ZStack(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 0) {
                                timeHeader
                                ForEach(store.channels) { ch in row(ch) }
                            }
                            // Now line.
                            Rectangle().fill(Color.red)
                                .frame(width: 2, height: headerHeight + rowHeight * CGFloat(store.channels.count))
                                .offset(x: x(Date()))
                                .allowsHitTesting(false)
                        }
                        .frame(width: width, alignment: .leading)
                    }
                    .scrollIndicators(.visible)
                    .frame(width: max(geo.size.width - channelWidth, 100), alignment: .leading)
                }
                .frame(width: geo.size.width, alignment: .leading)
            }
            }
        }
    }

    private var timeHeader: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<Int(hours * 2), id: \.self) { i in
                let t = start.addingTimeInterval(Double(i) * 1800)
                Text(t.formatted(date: .omitted, time: .shortened))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .offset(x: x(t) + 6, y: 6)
            }
        }
        .frame(width: width, height: headerHeight, alignment: .topLeading)
    }

    private func row(_ ch: LiveChannel) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(store.guide[ch.id] ?? []) { p in
                if let s = p.startDate, let e = p.endDate, e > start {
                    let left = max(x(s), 0)
                    let w = max(x(e) - left - 3, 20)
                    Button { select(p) } label: { block(p, live: s <= Date() && Date() < e) }
                        .buttonStyle(.plain)
                        .frame(width: w, height: rowHeight - 6)
                        .offset(x: left, y: 3)
                }
            }
        }
        .frame(width: width, height: rowHeight, alignment: .topLeading)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func block(_ p: BaseItem, live: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if store.isScheduled(p) || p.seriesTimerId != nil {
                    Image(systemName: p.seriesTimerId != nil ? "record.circle.fill" : "record.circle").foregroundStyle(.red)
                }
                Text(p.displayName).font(.caption.weight(.semibold)).lineLimit(1)
            }
            Text(p.programTimes ?? "").font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(live ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(live ? "On now" : "")
    }
}

/// A programme: watch its channel if it's on, record it or the series.
struct ProgramSheet: View {
    let program: BaseItem
    let play: (BaseItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var message: String?
    private var store: LiveTVStore { LiveTVStore.shared }

    private var current: BaseItem {
        store.guide[program.channelId ?? ""]?.first { $0.id == program.id } ?? program
    }
    private var isOn: Bool {
        guard let s = current.startDate, let e = current.endDate else { return false }
        return s <= Date() && Date() < e
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(current.displayName).font(.title3.weight(.bold))
                        if let t = current.episodeTitle { Text(t).font(.headline) }
                        Text([current.channelName, current.programTimes].compactMap { $0 }.joined(separator: " \u{00B7} "))
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let p = current.programProgress { ProgressView(value: p) }
                    }
                    if let o = current.overview { Text(o).foregroundStyle(.secondary) }
                }
                Section {
                    if isOn, let cid = current.channelId, let ch = store.channels.first(where: { $0.id == cid }) {
                        Button { play(ch.item) } label: { Label("Watch Now", systemImage: "play.fill") }
                    }
                    if store.isScheduled(current) {
                        Button(role: .destructive) { run { try await store.cancelRecording(of: current) } } label: {
                            Label("Cancel Recording", systemImage: "record.circle")
                        }
                    } else {
                        Button { run { try await store.record(current) } } label: { Label("Record", systemImage: "record.circle") }
                    }
                    if store.isSeries(current) || current.seriesTimerId != nil {
                        if let sid = current.seriesTimerId, let st = store.seriesTimers.first(where: { $0.id == sid }) {
                            Button(role: .destructive) { run { try await store.cancel(st) } } label: {
                                Label("Stop Recording Series", systemImage: "record.circle.fill")
                            }
                        } else {
                            Button { run { try await store.recordSeries(current) } } label: {
                                Label("Record Series", systemImage: "record.circle.fill")
                            }
                        }
                    }
                } footer: {
                    if store.isSeries(current) && current.seriesTimerId == nil {
                        Text("Record Series records every episode, using your server's recording settings.")
                    }
                }
                .disabled(busy)
                if let message { Section { Text(message).foregroundStyle(.secondary) } }
            }
            .formStyle(.grouped)
            .navigationTitle("Programme")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(width: 440, height: 460)
        #endif
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        Task {
            do { try await work(); message = nil } catch { message = error.localizedDescription }
            busy = false
        }
    }
}

/// One channel in the guide: logo, number, what's on now and next.
struct ChannelRow: View {
    let channel: LiveChannel
    let nowNext: (now: BaseItem?, next: BaseItem?)

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.secondary.opacity(0.12))
                ArtworkImage(channel.item.imageURL(.primary, width: 200), contentMode: .fit, placeholderIcon: "tv", maxPixel: 200)
                    .padding(6)
            }
            .frame(width: 84, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let n = channel.item.channelNumber { Text(n).font(.caption.monospacedDigit().weight(.bold)).foregroundStyle(.secondary) }
                    Text(channel.item.displayName).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                }
                if let now = nowNext.now {
                    HStack(spacing: 6) {
                        if now.timerId != nil || LiveTVStore.shared.isScheduled(now) {
                            Image(systemName: "record.circle.fill").foregroundStyle(.red).font(.caption)
                        }
                        Text(now.displayName).font(.headline).lineLimit(1)
                    }
                    if let p = now.programProgress {
                        ProgressView(value: p).tint(.accentColor).frame(maxWidth: 240)
                    }
                    Text([now.programTimes, nowNext.next.map { "Then " + $0.displayName }].compactMap { $0 }.joined(separator: " \u{00B7} "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text("No guide information").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

/// A channel's upcoming programmes, to watch or record.
struct ChannelScheduleView: View {
    let channel: LiveChannel
    let play: (BaseItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var busy: String?
    @State private var message: String?
    private var store: LiveTVStore { LiveTVStore.shared }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { play(channel.item) } label: { Label("Watch \(channel.item.displayName)", systemImage: "play.fill") }
                }
                Section("Coming Up") {
                    ForEach(store.guide[channel.id] ?? []) { p in
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(p.programTimes ?? "").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Text(p.displayName).font(.headline)
                                if let t = p.episodeTitle { Text(t).font(.subheadline) }
                                if let o = p.overview { Text(o).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                            }
                            Spacer()
                            let scheduled = store.isScheduled(p)
                            Button {
                                Task { await toggle(p, scheduled: scheduled) }
                            } label: {
                                if busy == p.id { ProgressView().controlSize(.small) }
                                else { Image(systemName: scheduled ? "record.circle.fill" : "record.circle").font(.title2) }
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(scheduled ? Color.red : Color.secondary)
                            .accessibilityLabel(scheduled ? "Cancel recording" : "Record")
                        }
                    }
                }
                if let message { Section { Text(message).foregroundStyle(.secondary) } }
            }
            .navigationTitle(channel.item.displayName)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(width: 520, height: 600)
        #endif
    }

    private func toggle(_ p: BaseItem, scheduled: Bool) async {
        busy = p.id
        defer { busy = nil }
        do {
            if scheduled { try await store.cancelRecording(of: p) } else { try await store.record(p) }
            message = nil
        } catch {
            message = (scheduled ? "Couldn't cancel: " : "Couldn't schedule: ") + error.localizedDescription
        }
    }
}
