import SwiftUI
import WidgetKit

struct WatchEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct WatchProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchEntry { WatchEntry(date: .now, snapshot: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (WatchEntry) -> Void) {
        completion(WatchEntry(date: .now, snapshot: context.isPreview ? (WidgetSnapshot.load() ?? .sample) : WidgetSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchEntry>) -> Void) {
        // The app reloads widgets whenever its lists change; this is a fallback.
        let entry = WatchEntry(date: .now, snapshot: WidgetSnapshot.load())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(3600))))
    }
}

struct ContinueWatchingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ContinueWatching", provider: WatchProvider()) { entry in
            ContinueWatchingView(entry: entry)
                .containerBackground(for: .widget) { Color.black }
        }
        .configurationDisplayName("Continue Watching")
        .description("Pick up where you left off, and what's next in your shows.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct ContinueWatchingView: View {
    let entry: WatchEntry
    @Environment(\.widgetFamily) private var family

    private var entries: [WidgetSnapshot.Entry] { entry.snapshot?.entries ?? [] }

    var body: some View {
        if entry.snapshot?.signedIn == false {
            message("Sign in to Cinera to see what to watch next.")
        } else if entries.isEmpty {
            message("Nothing to continue. Start something in Cinera.")
        } else {
            switch family {
            case .systemSmall: small(entries[0])
            case .systemMedium: medium
            default: large
            }
        }
    }

    private func message(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "play.rectangle.fill").font(.title2).foregroundStyle(accent)
            Text(text).font(.caption).foregroundStyle(.white.opacity(0.8))
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    private func small(_ e: WidgetSnapshot.Entry) -> some View {
        ZStack(alignment: .bottomLeading) {
            Thumb(name: e.image)
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 3) {
                Text(e.isNext ? "UP NEXT" : "CONTINUE").font(.system(size: 9, weight: .heavy)).foregroundStyle(accent)
                Text(e.title).font(.caption.weight(.bold)).lineLimit(2)
                if let p = e.progress { ProgressBar(value: p) }
            }
            .foregroundStyle(.white)
            .padding(12)
        }
        .widgetURL(URL(string: "cinera://play/\(e.id)"))
    }

    private var medium: some View {
        HStack(spacing: 8) {
            ForEach(entries.prefix(2)) { e in
                Link(destination: URL(string: "cinera://play/\(e.id)")!) { tile(e) }
            }
        }
        .padding(10)
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Continue Watching").font(.headline).foregroundStyle(.white)
            ForEach(entries.prefix(4)) { e in
                Link(destination: URL(string: "cinera://play/\(e.id)")!) {
                    HStack(spacing: 10) {
                        Thumb(name: e.image)
                            .frame(width: 96, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            if let s = e.subtitle { Text(s).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
                            if let p = e.progress { ProgressBar(value: p).frame(width: 120) }
                            else if e.isNext { Text("Up next").font(.caption2.weight(.semibold)).foregroundStyle(accent) }
                        }
                        .foregroundStyle(.white)
                        Spacer(minLength: 0)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
    }

    private func tile(_ e: WidgetSnapshot.Entry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Thumb(name: e.image)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .bottom) { if let p = e.progress { ProgressBar(value: p).padding(5) } }
            Text(e.title).font(.caption.weight(.semibold)).lineLimit(1)
            Text(e.subtitle ?? (e.isNext ? "Up next" : "")).font(.caption2).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Thumb: View {
    let name: String?
    var body: some View {
        if let url = WidgetSnapshot.imageURL(name), let data = try? Data(contentsOf: url) {
            #if os(iOS)
            if let img = UIImage(data: data) { Image(uiImage: img).resizable().aspectRatio(contentMode: .fill) } else { fallback }
            #else
            if let img = NSImage(data: data) { Image(nsImage: img).resizable().aspectRatio(contentMode: .fill) } else { fallback }
            #endif
        } else {
            fallback
        }
    }
    private var fallback: some View {
        ZStack { Color.white.opacity(0.08); Image(systemName: "film").foregroundStyle(.white.opacity(0.4)) }
    }
}

private struct ProgressBar: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3))
                Capsule().fill(accent).frame(width: g.size.width * max(0, min(value, 1)))
            }
        }
        .frame(height: 3)
    }
}

extension WidgetSnapshot {
    static let sample = WidgetSnapshot(updated: .now, signedIn: true, entries: [
        .init(id: "1", title: "A Film", subtitle: "2024", progress: 0.4, image: nil, isNext: false),
        .init(id: "2", title: "A Show", subtitle: "S1 · E3", progress: nil, image: nil, isNext: true),
    ])
}
