import SwiftUI

/// "Add to Playlist" submenu for context menus: existing playlists and
/// "New Playlist…".
public struct AddToPlaylistMenu: View {
    let items: [BaseItem]
    private var store: PlaylistStore { PlaylistStore.shared }

    public init(items: [BaseItem]) { self.items = items }

    public var body: some View {
        Menu {
            Button { store.pendingNew = items } label: { Label("New Playlist\u{2026}", systemImage: "plus") }
            if !store.playlists.isEmpty { Divider() }
            ForEach(store.playlists) { p in
                Button(p.displayName) { Task { await store.add(items, to: p) } }
            }
        } label: {
            Label("Add to Playlist", systemImage: "text.badge.plus")
        }
        .task { await store.load() }
    }
}

/// Names a new playlist holding `items`.
public struct NewPlaylistSheet: View {
    let items: [BaseItem]
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var busy = false

    public init(items: [BaseItem]) { self.items = items }

    public var body: some View {
        NavigationStack {
            Form {
                TextField("Playlist name", text: $name)
                    .onSubmit { Task { await create() } }
                if let first = items.first {
                    Text(items.count == 1 ? "Starts with \(Fmt.title(first))." : "Starts with \(items.count) titles.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("New Playlist")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { Task { await create() } }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                }
            }
        }
        #if os(macOS)
        .frame(width: 380, height: 200)
        #endif
    }

    private func create() async {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        busy = true
        _ = await PlaylistStore.shared.create(named: n, with: items)
        busy = false
        dismiss()
    }
}

/// Renames a playlist.
public struct RenamePlaylistSheet: View {
    let playlist: BaseItem
    let done: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String

    public init(playlist: BaseItem, done: @escaping (String) -> Void) {
        self.playlist = playlist
        self.done = done
        _name = State(initialValue: playlist.displayName)
    }

    public var body: some View {
        NavigationStack {
            Form { TextField("Playlist name", text: $name) }
                .formStyle(.grouped)
                .navigationTitle("Rename Playlist")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            let n = name.trimmingCharacters(in: .whitespaces)
                            Task { await PlaylistStore.shared.rename(playlist, to: n); done(n) }
                            dismiss()
                        }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
        }
        #if os(macOS)
        .frame(width: 380, height: 160)
        #endif
    }
}

public extension View {
    /// Shows the "New Playlist" sheet asked for by any Add to Playlist menu.
    func newPlaylistSheet() -> some View {
        sheet(isPresented: Binding(get: { PlaylistStore.shared.pendingNew != nil },
                                   set: { if !$0 { PlaylistStore.shared.pendingNew = nil } })) {
            NewPlaylistSheet(items: PlaylistStore.shared.pendingNew ?? [])
        }
    }
}
