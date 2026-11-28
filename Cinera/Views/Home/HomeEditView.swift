import SwiftUI
import CineraCore

/// Reorder and toggle home rows.
struct HomeEditView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var editingRow: CustomRow?
    @State private var showPaywall = false
    private var layout: HomeLayout { HomeLayout.shared }
    private var library: LibraryStore { LibraryStore.shared }

    var body: some View {
        @Bindable var layout = layout
        NavigationStack {
            List {
                Section {
                    ForEach($layout.sections) { $section in
                        HStack(spacing: 14) {
                            if let custom = section.custom {
                                Button { editingRow = custom } label: { Image(systemName: "pencil.circle") }
                                    .buttonStyle(.borderless)
                            }
                            Image(systemName: section.kind.icon)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(section.enabled ? Color.cineraAccent : .secondary)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(section.editorTitle)
                                Text(section.editorDetail).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $section.enabled).labelsHidden()
                        }
                    }
                    .onMove { layout.move(from: $0, to: $1) }
                    .onDelete { idx in
                        for i in idx where layout.sections[i].custom != nil { layout.remove(layout.sections[i].id) }
                    }
                } footer: {
                    Text("Drag to reorder. Changes apply straight away.")
                }
                Section {
                    Button {
                        if ProStore.shared.isPro { editingRow = CustomRow(title: "My Row") } else { showPaywall = true }
                    } label: {
                        HStack { Label("Add Custom Row", systemImage: "plus.circle"); if !ProStore.shared.isPro { ProBadge() } }
                    }
                } footer: {
                    Text("Build a row from filters, like unwatched 4K films or 90s comedies.")
                }
                Section {
                    Button("Reset to Default", role: .destructive) { layout.reset(); layout.syncLibraries(library.libraries) }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Customise Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.large])
        .sheet(item: $editingRow) { row in
            CustomRowEditor(row: row) { saved in
                if HomeLayout.shared.sections.contains(where: { $0.custom?.id == saved.id }) { HomeLayout.shared.updateCustom(saved) }
                else { HomeLayout.shared.addCustom(saved) }
                Task { await LibraryStore.shared.loadCustomRows() }
            }
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }

    private func title(_ s: HomeSection) -> String {
        if let c = s.custom { return c.title }
        if s.kind == .library, let id = s.libraryId {
            return "Latest in " + (library.libraries.first { $0.id == id }?.displayName ?? "Library")
        }
        return s.kind.title
    }
}

struct CustomRowEditor: View {
    @State var row: CustomRow
    let save: (CustomRow) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var genres: [String] = []
    @State private var playlists: [BaseItem] = []
    private let decades = [2020, 2010, 2000, 1990, 1980, 1970, 1960, 1950]

    var body: some View {
        NavigationStack {
            Form {
                TextField("Row Title", text: $row.title)
                Picker("Source", selection: $row.playlistId) {
                    Text("Filters").tag(String?.none)
                    ForEach(playlists) { Text("Playlist: \($0.displayName)").tag(String?.some($0.id)) }
                }
                if row.playlistId != nil {
                    Toggle("Only Unwatched", isOn: Binding(get: { row.watch == .unwatched },
                                                           set: { row.watch = $0 ? .unwatched : .all }))
                }
                if row.playlistId == nil {
                Section("Include") {
                    Toggle("Films", isOn: $row.showsFilms)
                    Toggle("TV Shows", isOn: $row.showsShows)
                    Picker("Library", selection: $row.libraryId) {
                        Text("All Libraries").tag(String?.none)
                        ForEach(LibraryStore.shared.visibleLibraries) { Text($0.displayName).tag(String?.some($0.id)) }
                    }
                }
                Section("Filters") {
                    Picker("Show", selection: $row.watch) { ForEach(WatchFilter.allCases) { Text($0.label).tag($0) } }
                    Picker("Genre", selection: $row.genre) {
                        Text("Any").tag(String?.none)
                        ForEach(genres, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    Picker("Decade", selection: $row.decade) {
                        Text("Any").tag(Int?.none)
                        ForEach(decades, id: \.self) { Text("\(String($0))s").tag(Int?.some($0)) }
                    }
                    Picker("Resolution", selection: $row.resolution) { ForEach(ResolutionFilter.allCases) { Text($0.label).tag($0) } }
                    Picker("Order", selection: $row.sort) { ForEach(SortOrder.allCases) { Text($0.label).tag($0) } }
                }
                }
            }
            .navigationTitle("Custom Row")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(row); dismiss() }.disabled(row.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .task {
                guard let client = Session.shared.client else { return }
                genres = (try? await client.genres(parentId: row.libraryId, types: row.types)) ?? []
                playlists = (try? await client.playlists()) ?? []
            }
        }
    }
}
