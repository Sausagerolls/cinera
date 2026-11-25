import SwiftUI

/// Draws the current subtitle cue above the video. Size scales with the
/// video frame and the user's subtitle size setting.
public struct SubtitleOverlay: View {
    let text: String?
    let raised: Bool

    public init(text: String?, raised: Bool) {
        self.text = text
        self.raised = raised
    }

    public var body: some View {
        GeometryReader { g in
            let px = PlayerPreferences.shared
            let size = max(min(g.size.width, g.size.height * 1.78) * 0.032, 14) * PlaybackSettings.shared.subtitleScale
            let lift = g.size.height * px.effectivePosition * 0.4
            VStack {
                Spacer()
                if let text {
                    let label = Text(text)
                        .font(.system(size: size, weight: px.effectiveBold ? .semibold : .regular, design: px.effectiveFont.design))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(px.effectiveColour.color)
                    Group {
                        switch px.effectiveBackdrop {
                        case .shadow:
                            label
                                .shadow(color: .black, radius: 1)
                                .shadow(color: .black.opacity(0.8), radius: 3, y: 1)
                                .padding(.horizontal, 10).padding(.vertical, 4)
                        case .outline:
                            ZStack {
                                ForEach(0..<8, id: \.self) { i in
                                    let a = Double(i) * .pi / 4
                                    label.foregroundStyle(.black).offset(x: cos(a) * 1.6, y: sin(a) * 1.6)
                                }
                                label
                            }
                            .padding(.horizontal, 10).padding(.vertical, 4)
                        case .box:
                            label
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .frame(maxWidth: g.size.width * 0.85)
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, (raised ? g.size.height * 0.2 : g.size.height * 0.06) + lift)
            .animation(.easeOut(duration: 0.12), value: text)
            .animation(.easeInOut(duration: 0.25), value: raised)
        }
        .allowsHitTesting(false)
    }
}
