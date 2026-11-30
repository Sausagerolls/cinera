import SwiftUI

/// Player bar for Live TV in place of the scrubber: a LIVE badge and the
/// programme on now with how far through it is.
public struct LiveProgramBar: View {
    let controller: PlayerController

    public init(controller: PlayerController) { self.controller = controller }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { _ in
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("LIVE")
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.red, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    Text(controller.liveProgram?.displayName ?? controller.item.displayName)
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer()
                    if let t = controller.liveProgram?.programTimes {
                        Text(t).font(.caption.monospacedDigit())
                    }
                }
                if let p = controller.liveProgram?.programProgress {
                    ProgressView(value: p).tint(.red)
                }
            }
            .foregroundStyle(.white)
        }
        .accessibilityElement(children: .combine)
    }
}
