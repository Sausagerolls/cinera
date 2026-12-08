import Foundation
import Observation
import SwiftUI

/// A sidebar entry the user can reorder or hide (Mac sidebar, iPad
/// slide-out sidebar). Some only appear when they apply (Live TV with
/// channels, Server for administrators, Search on iPad).
public enum SidebarEntry: String, CaseIterable, Identifiable, Codable, Sendable {
    case home, films, shows, liveTV, search, collections, playlists, watchlist, history, downloads, stats, server, libraries
    /// Small live panels rather than links.
    case downloadWidget, storageWidget, elsewhereWidget, upNextWidget, liveTVWidget, serverWidget

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .home: return "Home"
        case .films: return "Films"
        case .shows: return "TV Shows"
        case .liveTV: return "Live TV"
        case .search: return "Search"
        case .collections: return "Collections"
        case .playlists: return "Playlists"
        case .watchlist: return "Watchlist"
        case .history: return "History"
        case .downloads: return "Downloads"
        case .stats: return "Stats"
        case .server: return "Server"
        case .libraries: return "Libraries"
        case .downloadWidget: return "Download Progress"
        case .storageWidget: return "Storage"
        case .elsewhereWidget: return "On Other Devices"
        case .upNextWidget: return "Up Next"
        case .liveTVWidget: return "Live TV On Now"
        case .serverWidget: return "Server Activity"
        }
    }

    public var isWidget: Bool { [.downloadWidget, .storageWidget, .elsewhereWidget, .upNextWidget, .liveTVWidget, .serverWidget].contains(self) }

    public var icon: String {
        switch self {
        case .home: return "house"
        case .films: return "film"
        case .shows: return "tv"
        case .liveTV: return "dot.radiowaves.left.and.right"
        case .search: return "magnifyingglass"
        case .collections: return "square.stack"
        case .playlists: return "music.note.list"
        case .watchlist: return "bookmark"
        case .history: return "clock.arrow.circlepath"
        case .downloads: return "arrow.down.circle"
        case .stats: return "chart.bar.xaxis"
        case .server: return "server.rack"
        case .libraries: return "rectangle.stack"
        case .downloadWidget: return "arrow.down.circle.dotted"
        case .storageWidget: return "internaldrive"
        case .elsewhereWidget: return "rectangle.on.rectangle"
        case .upNextWidget: return "play.circle"
        case .liveTVWidget: return "dot.radiowaves.left.and.right"
        case .serverWidget: return "server.rack"
        }
    }

    /// Home is always there, so the app always has somewhere to land.
    public var canHide: Bool { self != .home }

    /// Off until the user switches them on.
    static let defaultHidden: Set<SidebarEntry> = [.storageWidget, .elsewhereWidget, .upNextWidget, .liveTVWidget, .serverWidget]
}

/// The user's order and hidden entries for the sidebar. Syncs with iCloud
/// along with other settings.
@MainActor
@Observable
public final class SidebarLayout {
    public static let shared = SidebarLayout()
    static let key = "cinera.sidebarLayout"

    public private(set) var order: [SidebarEntry]
    public private(set) var hidden: Set<SidebarEntry>

    private struct Stored: Codable { var order: [SidebarEntry]; var hidden: [SidebarEntry] }

    private init() {
        (order, hidden) = Self.load()
    }

    private static func load() -> ([SidebarEntry], Set<SidebarEntry>) {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "shotAllWidgets") { return (SidebarEntry.allCases, []) }
        #endif
        guard let data = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(Stored.self, from: data) else { return (SidebarEntry.allCases, SidebarEntry.defaultHidden) }
        // Entries added in later versions go at the end, with their default visibility.
        let added = SidebarEntry.allCases.filter { !s.order.contains($0) }
        return (s.order + added, Set(s.hidden).union(SidebarEntry.defaultHidden.intersection(added)))
    }

    /// Picks up a layout that arrived from another device (iCloud).
    public func reload() { (order, hidden) = Self.load() }

    /// Entries in order, shown ones only.
    public var visible: [SidebarEntry] { order.filter { !hidden.contains($0) } }

    public func isShown(_ e: SidebarEntry) -> Bool { !hidden.contains(e) }

    public func setShown(_ e: SidebarEntry, _ shown: Bool) {
        guard e.canHide || shown else { return }
        if shown { hidden.remove(e) } else { hidden.insert(e) }
        save()
    }

    public func move(from: IndexSet, to: Int) {
        order.move(fromOffsets: from, toOffset: to)
        save()
    }

    public func reset() {
        order = SidebarEntry.allCases
        hidden = SidebarEntry.defaultHidden
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(Stored(order: order, hidden: Array(hidden))) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

/// Reorder (drag) and show or hide sidebar entries.
public struct SidebarCustomizer: View {
    /// Entries this platform has (e.g. Search is in the Mac sidebar's field).
    let available: [SidebarEntry]
    private var layout: SidebarLayout { SidebarLayout.shared }

    public init(available: [SidebarEntry]) { self.available = available }

    public var body: some View {
        List {
            Section {
                ForEach(layout.order.filter { available.contains($0) }) { e in
                    HStack(spacing: 12) {
                        Image(systemName: e.icon).frame(width: 22).foregroundStyle(Color.cineraAccent)
                        Text(e.title)
                        if e.isWidget {
                            Text("Widget").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.15), in: Capsule())
                        }
                        Spacer()
                        Toggle(e.title, isOn: Binding(get: { layout.isShown(e) }, set: { layout.setShown(e, $0) }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .disabled(!e.canHide)
                    }
                }
                .onMove { from, to in
                    // Moves within the filtered list map onto the full order.
                    let shown = layout.order.filter { available.contains($0) }
                    var moved = shown
                    moved.move(fromOffsets: from, toOffset: to)
                    let rest = layout.order.filter { !available.contains($0) }
                    let full = moved + rest
                    SidebarLayout.shared.apply(order: full)
                }
            } footer: {
                Text("Drag to reorder. Switch off what you don't use. Widgets show live information; Live TV and Server widgets only appear when your server has them. Live TV and Server only appear when your server has them. Syncs with iCloud.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Button("Reset to Default") { layout.reset() }
            }
        }
        #if os(iOS)
        .environment(\.editMode, .constant(.active))
        #endif
    }
}

extension SidebarLayout {
    func apply(order newOrder: [SidebarEntry]) {
        order = newOrder
        save()
    }
}
