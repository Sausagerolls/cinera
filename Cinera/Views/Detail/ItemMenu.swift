import SwiftUI
import CineraCore

/// Context menu shared by every card.
struct ItemMenu: View {
    let item: BaseItem
    @Environment(PlayerPresenter.self) private var presenter

    var body: some View {
        if item.isPlayable {
            Button { presenter.play(item) } label: {
                Label(item.progress != nil ? "Resume" : "Play", systemImage: "play.fill")
            }
            if item.progress != nil {
                Button { presenter.play(item, from: 0) } label: {
                    Label("Play from Beginning", systemImage: "arrow.counterclockwise")
                }
            }
        }
        if item.isEpisode, let sid = item.seriesId {
            NavigationLink(value: BaseItem(id: sid, name: item.seriesName, type: .series)) {
                Label("Go to Show", systemImage: "tv")
            }
        }
        if !Connectivity.shared.isOffline {
            Button {
                Task { _ = await LibraryStore.shared.setPlayed(item, !item.isPlayed) }
            } label: {
                Label(item.isPlayed ? "Mark as Unwatched" : "Mark as Watched",
                      systemImage: item.isPlayed ? "eye.slash" : "eye")
            }
            Button {
                Task { _ = await LibraryStore.shared.toggleFavourite(item) }
            } label: {
                Label(item.isFavorite ? "Remove from Favourites" : "Add to Favourites",
                      systemImage: item.isFavorite ? "heart.slash" : "heart")
            }
            if item.isPlayable || item.isSeries || item.isSeason {
                AddToPlaylistMenu(items: [item])
            }
        }
        if item.isPlayable {
            let dl = DownloadManager.shared
            if dl.record(for: item.id) != nil {
                Button(role: .destructive) { dl.delete(item.id) } label: {
                    Label("Remove Download", systemImage: "trash")
                }
            } else if !Connectivity.shared.isOffline {
                Button { dl.download(item) } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }
            }
        }
    }
}
