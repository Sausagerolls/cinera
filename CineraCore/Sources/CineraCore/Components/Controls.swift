import SwiftUI

public struct PrimaryButton: View {
    let title: String
    var icon: String? = nil
    var busy = false
    var disabled = false
    let action: () -> Void

    public init(title: String, icon: String? = nil, busy: Bool = false, disabled: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.busy = busy; self.disabled = disabled; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            ZStack {
                if busy {
                    ProgressView().tint(Color.onCineraAccent)
                } else {
                    Label {
                        Text(title)
                    } icon: {
                        if let icon { Image(systemName: icon) }
                    }
                    .font(.headline)
                }
            }
            .foregroundStyle(Color.onCineraAccent)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(Color.cineraAccent.opacity(disabled ? 0.4 : 1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .disabled(busy || disabled)
    }
}

/// Gentle press-down scale used for cards and buttons.
public struct PressScaleStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

/// The app mark: a play symbol inside a glowing film frame.
public struct AppGlyph: View {
    var size: CGFloat = 64
    public init(size: CGFloat = 64) { self.size = size }
    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(LinearGradient(colors: [Color.cineraAccent, Color.cineraAccent.opacity(0.55)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "play.fill")
                .font(.system(size: size * 0.42, weight: .black))
                .foregroundStyle(Color.onCineraAccent)
                .offset(x: size * 0.03)
        }
        .frame(width: size, height: size)
        .shadow(color: Color.cineraAccent.opacity(0.45), radius: size * 0.3)
    }
}

public struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    public init(title: String, selected: Bool, action: @escaping () -> Void) {
        self.title = title; self.selected = selected; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(height: 34)
                .foregroundStyle(selected ? Color.onCineraAccent : .primary)
                .background {
                    if selected { Capsule().fill(Color.cineraAccent) }
                    else { Capsule().fill(Color.cineraSurface) }
                }
                .overlay(Capsule().stroke(Color.cineraStroke))
        }
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.25), value: selected)
    }
}

public struct ProBadge: View {
    public init() {}
    public var body: some View {
        Text("PRO")
            .font(.caption2.weight(.heavy))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(Color.onCineraAccent)
            .background(Color.cineraAccent, in: Capsule())
    }
}

/// The title's logo art, or styled text when there is none.
public struct TitleLogo: View {
    let item: BaseItem
    var maxWidth: CGFloat = 300
    var maxHeight: CGFloat = 100
    var alignment: Alignment = .center
    public init(item: BaseItem, maxWidth: CGFloat = 300, maxHeight: CGFloat = 100, alignment: Alignment = .center) {
        self.item = item; self.maxWidth = maxWidth; self.maxHeight = maxHeight; self.alignment = alignment
    }

    public var body: some View {
        let showItem = item.isEpisode ? (item.seriesName ?? item.displayName) : item.displayName
        if let url = item.imageURL(.logo, width: 800) {
            ArtworkImage(url, contentMode: .fit, placeholderIcon: nil, maxPixel: 800)
                .frame(maxWidth: maxWidth, maxHeight: maxHeight, alignment: alignment)
                .shadow(color: .black.opacity(0.5), radius: 12)
                .accessibilityLabel(showItem)
        } else {
            Text(showItem)
                .font(.system(size: 34, weight: .heavy, design: .serif))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .shadow(color: .black.opacity(0.6), radius: 10)
        }
    }
}


public extension View {
    /// Fades the left and right edges, for horizontally scrolling rows, so
    /// content softly disappears instead of being cut off at a hard edge.
    func fadedEdges(_ width: CGFloat = 28) -> some View {
        mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: width)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: width)
            }
        }
    }
}
