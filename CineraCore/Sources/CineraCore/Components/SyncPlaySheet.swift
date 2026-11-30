import SwiftUI

/// Join or start a SyncPlay group, or see and leave the current one.
public struct SyncPlaySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var busy = false
    @State private var message: String?
    private var sync: SyncPlayManager { SyncPlayManager.shared }

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                if let g = sync.group {
                    Section {
                        LabeledContent("Group", value: g.groupName ?? "SyncPlay")
                        if let s = sync.groupState { LabeledContent("State", value: s) }
                        if let people = g.participants, !people.isEmpty {
                            LabeledContent("People", value: people.joined(separator: ", "))
                        }
                        Button("Leave Group", role: .destructive) {
                            Task { await sync.leave() }
                        }
                    } footer: {
                        Text("Play, pause and seeking are shared with everyone in the group, in any Jellyfin app on this server.")
                    }
                    if !sync.notices.isEmpty {
                        Section("Activity") {
                            ForEach(Array(sync.notices.suffix(6).enumerated()), id: \.offset) { Text($0.element).foregroundStyle(.secondary) }
                        }
                    }
                } else {
                    Section {
                        TextField("Group name", text: $name)
                        Button("Start a Group") { Task { await create() } }
                            .disabled(busy)
                    } header: {
                        Text("New Group")
                    } footer: {
                        Text("Watch in step with people using any Jellyfin app on your server: the web, Android, TV and other apps. Whatever you play next is shared with the group.")
                    }
                    Section("Groups on Your Server") {
                        if sync.groups.isEmpty {
                            Text("No groups yet.").foregroundStyle(.secondary)
                        }
                        ForEach(sync.groups) { g in
                            Button {
                                Task { await join(g) }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(g.groupName ?? "Group").foregroundStyle(.primary)
                                    Text([g.state, g.participants.map { "\($0.count) watching" }].compactMap { $0 }.joined(separator: " \u{00B7} "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .disabled(busy)
                        }
                    }
                }
                if let m = message ?? sync.error { Section { Text(m).foregroundStyle(.secondary) } }
            }
            .formStyle(.grouped)
            .navigationTitle("SyncPlay")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .automatic) {
                    Button { Task { await sync.refreshGroups() } } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Refresh groups")
                }
            }
            .task {
                if name.isEmpty { name = "\(Session.shared.userName ?? "Cinera")'s group" }
                await sync.refreshGroups()
            }
        }
        #if os(macOS)
        .frame(width: 460, height: 500)
        #endif
    }

    private func create() async {
        busy = true
        defer { busy = false }
        do { try await sync.create(name: name.isEmpty ? "Cinera" : name); message = nil }
        catch { message = "Couldn't start the group: \(error.localizedDescription)" }
    }

    private func join(_ g: SyncPlayGroup) async {
        busy = true
        defer { busy = false }
        do { try await sync.join(g); message = nil }
        catch { message = "Couldn't join: \(error.localizedDescription)" }
    }
}

/// Small badge in the player while in a SyncPlay group.
public struct SyncPlayBadge: View {
    public init() {}
    public var body: some View {
        let sync = SyncPlayManager.shared
        if let g = sync.group {
            HStack(spacing: 6) {
                Image(systemName: "play.rectangle.on.rectangle.fill")
                Text(g.groupName ?? "SyncPlay").lineLimit(1)
                if let n = g.participants?.count, n > 0 { Text("\u{00B7} \(n)") }
                if sync.groupState == "Waiting" || sync.groupState == "Buffering" {
                    ProgressView().controlSize(.mini)
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.black.opacity(0.55), in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("SyncPlay group \(g.groupName ?? ""), \(sync.groupState ?? "")")
        }
    }
}
