import Foundation

/// Image URLs with sensible fallbacks: an episode without a thumb uses its
/// series' backdrop, a season without a poster uses the series poster, etc.
public extension BaseItem {
    /// Image tag for a type. Jellyfin sends "Primary", "Thumb"…; the key
    /// strategy doesn't touch dictionary keys, so accept either case.
    func imageTag(_ type: ImageType) -> String? {
        imageTags?[type.path] ?? imageTags?[type.rawValue]
    }

    @MainActor
    func imageURL(_ type: ImageType, width: Int) -> URL? {
        if let local = DownloadManager.shared.localArtwork(for: id, type: type) { return local }
        // Saved artwork of the show an episode or season belongs to.
        let dm = DownloadManager.shared
        let parent: String? = switch type {
        case .backdrop: parentBackdropItemId ?? seriesId
        case .logo: parentLogoItemId ?? seriesId
        case .thumb: isEpisode ? nil : (parentThumbItemId ?? seriesId)
        case .primary: (isEpisode || isSeason) && imageTag(.primary) == nil || isEpisode ? seriesId : nil
        case .banner: nil
        }
        if Connectivity.shared.isOffline, let parent, let local = dm.localArtwork(for: parent, type: type) { return local }
        #if os(iOS)
        if Connectivity.shared.isOffline {
            if let r = ShareClient.shared.artworkURL(for: id, type: type) { return r }
            if let sid = seriesId, type == .primary || type == .backdrop || type == .logo,
               let r = ShareClient.shared.artworkURL(for: sid, type: type) { return r }
        }
        #endif
        guard let client = Session.shared.client else { return nil }
        switch type {
        case .backdrop:
            if let tag = backdropImageTags?.first {
                return client.imageURL(itemId: id, type: .backdrop, tag: tag, width: width, index: 0)
            }
            if let pid = parentBackdropItemId, let tag = parentBackdropImageTags?.first {
                return client.imageURL(itemId: pid, type: .backdrop, tag: tag, width: width, index: 0)
            }
            if let tag = imageTag(.primary), isEpisode {
                return client.imageURL(itemId: id, type: .primary, tag: tag, width: width)
            }
            return nil
        case .thumb:
            if isEpisode, let tag = imageTag(.primary) {
                return client.imageURL(itemId: id, type: .primary, tag: tag, width: width)
            }
            if let tag = imageTag(.thumb) {
                return client.imageURL(itemId: id, type: .thumb, tag: tag, width: width)
            }
            if let pid = parentThumbItemId, let tag = parentThumbImageTag {
                return client.imageURL(itemId: pid, type: .thumb, tag: tag, width: width)
            }
            return imageURL(.backdrop, width: width)
        case .logo:
            if let tag = imageTag(.logo) {
                return client.imageURL(itemId: id, type: .logo, tag: tag, width: width)
            }
            if let pid = parentLogoItemId, let tag = parentLogoImageTag {
                return client.imageURL(itemId: pid, type: .logo, tag: tag, width: width)
            }
            return nil
        case .primary:
            if (isEpisode || isSeason), let sid = seriesId, let tag = seriesPrimaryImageTag,
               imageTag(.primary) == nil || isEpisode {
                return client.imageURL(itemId: sid, type: .primary, tag: tag, width: width)
            }
            if let tag = imageTag(.primary) {
                return client.imageURL(itemId: id, type: .primary, tag: tag, width: width)
            }
            return nil
        case .banner:
            if let tag = imageTag(.banner) {
                return client.imageURL(itemId: id, type: .banner, tag: tag, width: width)
            }
            return nil
        }
    }

    /// Episode still for episode rows (never the series poster).
    @MainActor
    func episodeStillURL(width: Int) -> URL? {
        if let local = DownloadManager.shared.localArtwork(for: id, type: .primary) { return local }
        #if os(iOS)
        if Connectivity.shared.isOffline, let r = ShareClient.shared.artworkURL(for: id, type: .primary) { return r }
        #endif
        guard let client = Session.shared.client, let tag = imageTag(.primary) else {
            return imageURL(.backdrop, width: width)
        }
        return client.imageURL(itemId: id, type: .primary, tag: tag, width: width)
    }
}
