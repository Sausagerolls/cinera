import SwiftUI
import Observation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Viewing preferences that change how titles are shown.
@MainActor
@Observable
public final class DisplayPreferences {
    public static let shared = DisplayPreferences()

    /// Blur the thumbnail and synopsis of episodes not watched yet.
    public var hideSpoilers: Bool = UserDefaults.standard.bool(forKey: "display.hideSpoilers") {
        didSet { UserDefaults.standard.set(hideSpoilers, forKey: "display.hideSpoilers") }
    }

    // Accessibility
    /// Fewer moving parts: no auto-advancing banners, zooms or bounces.
    public var reduceMotion: Bool = UserDefaults.standard.bool(forKey: "a11y.reduceMotion") {
        didSet { UserDefaults.standard.set(reduceMotion, forKey: "a11y.reduceMotion") }
    }
    /// Stronger shading behind text on artwork, and firmer outlines.
    public var increaseContrast: Bool = UserDefaults.standard.bool(forKey: "a11y.contrast") {
        didSet { UserDefaults.standard.set(increaseContrast, forKey: "a11y.contrast") }
    }
    /// Pick subtitles for the deaf and hard of hearing (SDH/CC) when there's a choice.
    public var preferSDH: Bool = UserDefaults.standard.bool(forKey: "a11y.sdh") {
        didSet { UserDefaults.standard.set(preferSDH, forKey: "a11y.sdh") }
    }
    /// Pick an audio description track when the title has one.
    public var preferAudioDescription: Bool = UserDefaults.standard.bool(forKey: "a11y.ad") {
        didSet { UserDefaults.standard.set(preferAudioDescription, forKey: "a11y.ad") }
    }

    /// The app's own switch or the system's.
    public var motionReduced: Bool {
        #if canImport(UIKit)
        return reduceMotion || UIAccessibility.isReduceMotionEnabled
        #else
        return reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #endif
    }

    private init() {}

    /// Picks up settings that arrived from another device (iCloud).
    public func reload() {
        let d = UserDefaults.standard
        if d.bool(forKey: "display.hideSpoilers") != hideSpoilers { hideSpoilers = d.bool(forKey: "display.hideSpoilers") }
        if d.bool(forKey: "a11y.reduceMotion") != reduceMotion { reduceMotion = d.bool(forKey: "a11y.reduceMotion") }
        if d.bool(forKey: "a11y.contrast") != increaseContrast { increaseContrast = d.bool(forKey: "a11y.contrast") }
        if d.bool(forKey: "a11y.sdh") != preferSDH { preferSDH = d.bool(forKey: "a11y.sdh") }
        if d.bool(forKey: "a11y.ad") != preferAudioDescription { preferAudioDescription = d.bool(forKey: "a11y.ad") }
    }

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
