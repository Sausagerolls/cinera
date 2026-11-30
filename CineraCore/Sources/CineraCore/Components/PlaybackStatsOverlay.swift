import SwiftUI

/// Live playback statistics drawn over the video (toggled from the player).
public struct PlaybackStatsOverlay: View {
    let controller: PlayerController

    public init(controller: PlayerController) { self.controller = controller }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let rows = controller.statsRows()
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Playback Statistics").font(.caption.weight(.bold))
                    Spacer(minLength: 16)
                    Button { controller.showStats = false } label: {
                        Image(systemName: "xmark").font(.caption2.weight(.bold))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close statistics")
                }
                .padding(.bottom, 3)
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 2) {
                    ForEach(rows) { r in
                        GridRow {
                            Text(r.title).foregroundStyle(.white.opacity(0.6))
                            Text(r.value).foregroundStyle(r.warn ? Color.orange : .white)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .font(.caption.monospaced())
            }
            .foregroundStyle(.white)
            .padding(12)
            .frame(maxWidth: 440, alignment: .leading)
            .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .textSelection(.enabled)
        }
    }
}
