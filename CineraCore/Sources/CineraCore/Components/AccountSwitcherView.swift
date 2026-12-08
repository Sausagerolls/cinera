import SwiftUI

/// Who's watching: every saved user, grouped by server, as large avatars.
/// Tap one to switch; add another user or server from here too.
public struct AccountSwitcherView: View {
    @Environment(\.dismiss) private var dismiss
    /// Opens the app's sign-in flow for another user or server.
    let addUser: () -> Void

    public init(addUser: @escaping () -> Void) { self.addUser = addUser }
    @State private var pinFor: Account?
    @State private var pinSettingsFor: Account?
    private var session: Session { Session.shared }
    private var locked: Bool { ParentalControls.shared.isLocked }

    /// Accounts by server, current server first.
    private var servers: [(name: String, accounts: [Account])] {
        let groups = Dictionary(grouping: session.accounts) { $0.displayServer }
        let current = session.current?.displayServer
        return groups.keys.sorted { a, b in
            if a == current { return true }
            if b == current { return false }
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }.map { ($0, groups[$0] ?? []) }
    }

    private let columns = [GridItem(.adaptive(minimum: 104, maximum: 140), spacing: 18)]

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    ForEach(servers, id: \.name) { server in
                        VStack(alignment: .leading, spacing: 14) {
                            Label(server.name, systemImage: "server.rack")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                                ForEach(server.accounts) { a in tile(a) }
                                if server.name == session.current?.displayServer { addTile }
                            }
                        }
                    }
                    if locked {
                        Label("Parental controls are on: unlock them in Settings to switch user.", systemImage: "lock.fill")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(20)
            }
            .background(CineraBackground())
            .sheet(item: $pinFor) { a in
                ProfilePinPrompt(account: a) {
                    session.switchTo(a)
                    dismiss()
                }
            }
            .sheet(item: $pinSettingsFor) { a in ProfilePinSettings(account: a) }
            .navigationTitle("Who's Watching?")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(width: 520, height: 420)
        #endif
    }

    private func tile(_ a: Account) -> some View {
        let current = a.id == session.current?.id
        return Button {
            guard !locked, !current else { return }
            if ProfileLock.shared.hasPin(a) { pinFor = a; return }
            session.switchTo(a)
            dismiss()
        } label: {
            VStack(spacing: 8) {
                UserAvatar(a, size: 84)
                    .overlay {
                        Circle().strokeBorder(current ? Color.cineraAccent : .clear, lineWidth: 3).padding(-5)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if current {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.black, Color.cineraAccent)
                                .offset(x: 4, y: 4)
                        }
                    }
                Text(a.userName).font(.subheadline.weight(current ? .bold : .medium)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .opacity(locked && !current ? 0.4 : 1)
        }
        .buttonStyle(PressScaleStyle())
        .disabled(locked && !current)
        .accessibilityLabel("\(a.userName) on \(a.displayServer)\(current ? ", current user" : "")")
        .contextMenu {
            Button { pinSettingsFor = a } label: {
                Label(ProfileLock.shared.hasPin(a) ? "Change or Remove PIN\u{2026}" : "Set a PIN\u{2026}", systemImage: "lock")
            }
        }
    }

    private var addTile: some View {
        Button { addUser() } label: {
            VStack(spacing: 8) {
                ZStack {
                    Circle().fill(.secondary.opacity(0.15))
                    Image(systemName: "plus").font(.title.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(width: 84, height: 84)
                Text("Add User").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .buttonStyle(PressScaleStyle())
        .disabled(locked)
        .accessibilityLabel("Add a user or server")
    }
}
