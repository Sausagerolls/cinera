import SwiftUI

/// Home row: what you're watching right now on another device. Tap to
/// carry on here from the same moment; it stops on the other device,
/// which shows that playback moved.
public struct ElsewhereRow: View {
    let cardWidth: CGFloat
    let play: (BaseItem, TimeInterval) -> Void
    private var handoff: PlaybackHandoff { PlaybackHandoff.shared }

    public init(cardWidth: CGFloat = 300, play: @escaping (BaseItem, TimeInterval) -> Void) {
        self.cardWidth = cardWidth
        self.play = play
    }

    public var body: some View {
        Group {
            if !handoff.elsewhere.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Watching on Another Device").font(.title3.weight(.bold))
                        .padding(.horizontal, 20)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(handoff.elsewhere) { s in card(s) }
                        }
                        .padding(.horizontal, 20)
                    }
                }
            }
        }
        // Keep it current while Home is on screen.
        .task {
            while !Task.isCancelled {
                await handoff.refresh()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private func card(_ s: AdminSession) -> some View {
        let item = s.nowPlayingItem
        let total = TimeInterval(item?.runTimeTicks ?? 0) / 10_000_000
        let pos = handoff.position(of: s)
        return Button {
            Task { if let r = await handoff.takeOver(s) { play(r.item, r.start) } }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    Color.clear.aspectRatio(16 / 9, contentMode: .fit)
                        .overlay {
                            ArtworkImage(item.flatMap { $0.isEpisode ? $0.episodeStillURL(width: 600) : ($0.imageURL(.thumb, width: 600) ?? $0.imageURL(.backdrop, width: 600)) },
                                         placeholderIcon: "play.rectangle", maxPixel: 600)
                                .spoilerBlur(item ?? BaseItem(id: ""))
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    HStack(spacing: 6) {
                        Image(systemName: icon(s))
                        Text(s.deviceName ?? "Another device").lineLimit(1)
                        if s.playState?.isPaused == true { Text("\u{00B7} Paused") }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(10)
                    if total > 0 {
                        WatchProgressBar(min(pos / total, 1)).padding(.horizontal, 10).padding(.bottom, 2)
                    }
                }
                Text(item.map { Fmt.title($0) } ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("Continue here from \(Fmt.clock(pos))").font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: cardWidth)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("\(item.map { Fmt.title($0) } ?? ""), playing on \(s.deviceName ?? "another device"). Continue here.")
    }

    private func icon(_ s: AdminSession) -> String {
        let d = (s.deviceName ?? "" + (s.client ?? "")).lowercased()
        if d.contains("iphone") { return "iphone" }
        if d.contains("ipad") { return "ipad" }
        if d.contains("mac") { return "laptopcomputer" }
        if d.contains("tv") { return "tv" }
        return "play.tv"
    }
}

/// Alert on the device playback moved away from.
public struct HandoffNoticeModifier: ViewModifier {
    public init() {}
    public func body(content: Content) -> some View {
        content.alert("Playback Handed Off",
                      isPresented: Binding(get: { PlaybackHandoff.shared.notice != nil },
                                           set: { if !$0 { PlaybackHandoff.shared.notice = nil } })) {
            Button("OK") { PlaybackHandoff.shared.notice = nil }
        } message: {
            Text(PlaybackHandoff.shared.notice ?? "")
        }
    }
}
