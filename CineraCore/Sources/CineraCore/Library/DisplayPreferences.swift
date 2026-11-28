import SwiftUI
import Observation

/// Viewing preferences that change how titles are shown.
@MainActor
@Observable
public final class DisplayPreferences {
    public static let shared = DisplayPreferences()

    /// Blur the thumbnail and synopsis of episodes not watched yet.
    public var hideSpoilers: Bool = UserDefaults.standard.bool(forKey: "display.hideSpoilers") {
        didSet { UserDefaults.standard.set(hideSpoilers, forKey: "display.hideSpoilers") }
    }

    private init() {}

    public func hides(_ item: BaseItem) -> Bool {
        hideSpoilers && item.isEpisode && item.userData?.played != true
    }
}

private struct SpoilerBlur: ViewModifier {
    let item: BaseItem
    let text: Bool
    @ViewBuilder
    func body(content: Content) -> some View {
        let hidden = DisplayPreferences.shared.hides(item)
        let blurred = content
            .blur(radius: hidden ? (text ? 5 : 22) : 0)
            .overlay {
                if hidden && !text {
                    Image(systemName: "eye.slash").font(.title3.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                        .accessibilityHidden(true)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: hidden)
        if hidden && text {
            blurred.accessibilityElement(children: .ignore).accessibilityLabel("Synopsis hidden until watched")
        } else {
            blurred
        }
    }
}

public extension View {
    /// Spoiler protection: blurs an unwatched episode's still or synopsis
    /// when "Hide Spoilers" is on.
    func spoilerBlur(_ item: BaseItem, text: Bool = false) -> some View {
        modifier(SpoilerBlur(item: item, text: text))
    }
}
