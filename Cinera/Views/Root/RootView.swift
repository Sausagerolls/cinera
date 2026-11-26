import SwiftUI
import CoreSpotlight
import CineraCore

struct RootView: View {
    @Environment(PlayerPresenter.self) private var presenter
    private var session: Session { Session.shared }

    var body: some View {
        @Bindable var presenter = presenter
        Group {
            if session.isAuthenticated {
                MainTabView()
                    .transition(.opacity)
            } else {
                ConnectView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: session.isAuthenticated)
        .fullScreenCover(item: $presenter.request) { req in
            PlayerScreen(item: req.item, startAt: req.startAt, queue: req.queue)
        }
        .onOpenURL { DeepLink.shared.handle(url: $0) }
        .onContinueUserActivity(CSSearchableItemActionType) { DeepLink.shared.handle(activity: $0) }
        .onChange(of: DeepLink.shared.pendingPlay) { _, item in
            guard let item else { return }
            DeepLink.shared.pendingPlay = nil
            presenter.play(item)
        }
        .task {
            CloudSettings.shared.start()
            SharePlayManager.shared.start()
        }
    }
}

enum AppTab: Hashable {
    case home, films, shows, downloads, search, settings
    case library(String)
}

struct MainTabView: View {
    @State private var tab: AppTab = .home
    @State private var homePath = NavigationPath()
    @Environment(\.horizontalSizeClass) private var hSize
    private var library: LibraryStore { LibraryStore.shared }
    private var connectivity: Connectivity { Connectivity.shared }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house.fill", value: AppTab.home) {
                TabStack(path: $homePath) { HomeView() }
            }
            Tab("Films", systemImage: "film", value: AppTab.films) {
                TabStack {
                    LibraryView(title: "Films", libraries: library.movieLibraries, types: [.movie])
                        .id(library.movieLibraries.map(\.id))
                }
            }
            Tab("TV Shows", systemImage: "tv", value: AppTab.shows) {
                TabStack {
                    LibraryView(title: "TV Shows", libraries: library.showLibraries, types: [.series])
                        .id(library.showLibraries.map(\.id))
                }
            }
            if hSize == .regular {
                Tab("Downloads", systemImage: "arrow.down.circle", value: AppTab.downloads) {
                    TabStack { DownloadsView() }
                }
                .badge(DownloadManager.shared.activeDownloads.count)
            }

            if hSize == .regular, !library.visibleLibraries.isEmpty {
                TabSection("Libraries") {
                    ForEach(library.visibleLibraries) { lib in
                        Tab(lib.displayName, systemImage: lib.libraryKind.icon, value: AppTab.library(lib.id)) {
                            TabStack {
                                LibraryView(title: lib.displayName, libraries: [lib],
                                            types: lib.libraryKind.itemTypes)
                            }
                        }
                    }
                }
            }

            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                TabStack { SettingsView() }
            }
            Tab(value: AppTab.search, role: .search) {
                TabStack { SearchView() }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        // Small pill above the tab bar instead of a strip over the navigation
        // bar's buttons (as in Bolera). Hidden in Offline Mode, which the user
        // turned on themselves.
        .overlay(alignment: .bottom) {
            if connectivity.showsOfflineNotice {
                OfflinePill().transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: connectivity.showsOfflineNotice)
        .onChange(of: DeepLink.shared.pendingOpen) { _, item in
            guard let item else { return }
            DeepLink.shared.pendingOpen = nil
            tab = .home
            homePath.append(item)
        }
        .onChange(of: Session.shared.current?.id) { _, _ in
            homePath = NavigationPath()
            Task {
                await library.loadLibraries()
                await library.loadHome(force: true)
            }
        }
        .task {
            await Session.shared.refreshProfile()
            await library.loadLibraries()
            HomeLayout.shared.syncLibraries(library.libraries)
            await DownloadManager.shared.applyRules()
        }
    }
}

/// A tab's navigation stack with the shared background and item routing.
struct TabStack<Content: View>: View {
    var path: Binding<NavigationPath>?
    @ViewBuilder var content: Content
    @Namespace private var zoom
    @State private var localPath = NavigationPath()

    init(path: Binding<NavigationPath>? = nil, @ViewBuilder content: () -> Content) {
        self.path = path
        self.content = content()
    }

    var body: some View {
        NavigationStack(path: path ?? $localPath) {
            content
                .contentMargins(.bottom, Connectivity.shared.showsOfflineNotice ? 44 : 0, for: .scrollContent)
                .background(CineraBackground())
                .navigationDestination(for: BaseItem.self) { item in
                    ItemDetailView(item: item)
                        .zoomDestination(item.id, zoom)
                }
                .navigationDestination(for: PlaylistsRoute.self) { _ in
                    PlaylistsView().background(CineraBackground())
                }
                .navigationDestination(for: LibraryLink.self) { link in
                    LibraryView(title: link.title, libraries: link.libraries, types: link.types)
                        .background(CineraBackground())
                }
        }
        .environment(\.zoomNamespace, zoom)
    }
}

/// Navigation value for "see all" links.
struct LibraryLink: Hashable {
    let title: String
    let libraries: [BaseItem]
    let types: [ItemKind]
}

/// Offline notice: a compact pill floating above the tab bar, so it never
/// covers navigation or toolbar buttons.
private struct OfflinePill: View {
    @Environment(\.horizontalSizeClass) private var hSize
    var body: some View {
        Button { Connectivity.shared.recheck() } label: {
            HStack(spacing: 8) {
                Image(systemName: "wifi.slash")
                Text("Offline · Tap to Reconnect").lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.9), in: Capsule())
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Offline. Tap to reconnect.")
        .padding(.bottom, hSize == .compact ? 68 : 12)
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}
