import SwiftUI

/// Vertical A–Z strip. Tap or drag along it: `pick` fires as the finger
/// or pointer moves onto each letter ("#" = top), so the list follows.
/// The bubble tracks the finger continuously, letters near it magnify, and
/// everything springs back when released.
public struct AlphabetScrubber: View {
    let letters: [String]
    let pick: (String?) -> Void

    @State private var dragY: CGFloat?
    @State private var current: String?
    private let follow = Animation.interactiveSpring(response: 0.22, dampingFraction: 0.86)
    /// Height per letter at most, so a short list stays a short strip.
    private let maxStep: CGFloat = 20

    /// `letters`: only those that have titles ("#" for numbers and symbols).
    public init(letters: [String] = ["#"] + (65...90).map { String(UnicodeScalar($0)!) }, pick: @escaping (String?) -> Void) {
        self.letters = letters
        self.pick = pick
    }

    public var body: some View {
        GeometryReader { outer in
            // Centred, and never taller than the space it's given.
            let height = min(outer.size.height, CGFloat(letters.count) * maxStep)
            strip
                .frame(height: height)
                .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(width: 34)
        .padding(.vertical, 8)
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: current)
        #endif
    }

    private var strip: some View {
        GeometryReader { g in
            let count = CGFloat(max(letters.count, 1))
            let step = g.size.height / count
            let active = dragY != nil

            ZStack(alignment: .top) {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .frame(width: active ? 30 : 22)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .shadow(color: .black.opacity(active ? 0.25 : 0), radius: 8)

                VStack(spacing: 0) {
                    ForEach(Array(letters.enumerated()), id: \.offset) { i, l in
                        let mag = magnification(index: i, step: step)
                        Text(l)
                            .font(.system(size: min(step * 0.72, 12), weight: .bold, design: .rounded))
                            .foregroundStyle(current == l ? Color.cineraAccent : .secondary)
                            .scaleEffect(1 + mag * 0.7)
                            .offset(x: -mag * 14)
                            .frame(maxWidth: .infinity)
                            .frame(height: step)
                    }
                }
                .frame(width: active ? 30 : 22)
                .frame(maxWidth: .infinity, alignment: .trailing)

                if let y = dragY, let current {
                    ZStack {
                        Circle()
                            .fill(Color.cineraAccent)
                            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                        Text(current)
                            .font(.system(size: 30, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color.onCineraAccent)
                            .contentTransition(.interpolate)
                    }
                    .frame(width: 58, height: 58)
                    .offset(x: -64, y: min(max(y, 0), g.size.height) - 29)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.scale(scale: 0.4, anchor: .trailing).combined(with: .opacity))
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    guard !letters.isEmpty else { return }
                    // Clamp to the strip so the bubble never leaves the screen.
                    let y = min(max(v.location.y, 0), g.size.height)
                    let i = min(max(Int(y / step), 0), Int(count) - 1)
                    let l = letters[i]
                    withAnimation(dragY == nil ? .spring(duration: 0.25) : follow) {
                        dragY = y
                        if l != current { current = l }
                    }
                    if l != lastPicked {
                        lastPicked = l
                        pick(l == "#" ? nil : l)
                    }
                }
                .onEnded { _ in
                    withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                        dragY = nil
                        current = nil
                    }
                    lastPicked = nil
                })
        }
    }

    @State private var lastPicked: String?

    /// 0…1, strongest under the finger, fading over ~3 letters.
    private func magnification(index: Int, step: CGFloat) -> CGFloat {
        guard let y = dragY else { return 0 }
        let centre = (CGFloat(index) + 0.5) * step
        let d = abs(centre - y) / (step * 3)
        return max(0, 1 - d * d)
    }
}

/// A user's server profile picture, or their initials when there isn't one.
/// Transparent pictures are drawn on their own, with nothing behind them.
public struct UserAvatar: View {
    let account: Account?
    let size: CGFloat
    @State private var image: CGImage?

    public init(_ account: Account?, size: CGFloat = 28) {
        self.account = account
        self.size = size
    }

    public var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Circle().fill(LinearGradient(colors: [Color.cineraAccent, Color.cineraAccent.opacity(0.55)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    Text(initials)
                        .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.onCineraAccent)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: account?.avatarURL) {
            guard let url = account?.avatarURL else { image = nil; return }
            image = await ImageLoader.shared.image(for: url, maxPixel: Int(size * 3))
        }
    }

    private var initials: String {
        let parts = (account?.userName ?? "?").split(separator: " ")
        return parts.prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
}

public enum ScrubberRule {
    /// The A–Z strip is worth showing when there are more titles than fit
    /// on screen at once (posters of `itemWidth` in `viewport`).
    public static func needed(total: Int, viewport: CGSize, itemWidth: CGFloat, spacing: CGFloat) -> Bool {
        guard viewport.width > 0, viewport.height > 0 else { return false }
        let columns = max(Int((viewport.width + spacing) / (itemWidth + spacing)), 1)
        let rows = max(Int(ceil(viewport.height / (itemWidth * 1.75 + spacing))), 1)
        return total > columns * rows
    }
}
