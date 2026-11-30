import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import Observation

/// Accent colour choices. Marquee Gold is the default and free; the others are Pro.
public enum AccentChoice: String, CaseIterable, Identifiable, Sendable {
    case gold, crimson, coral, violet, ocean, teal, lime, silver

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .gold: return "Marquee Gold"
        case .crimson: return "Velvet Crimson"
        case .coral: return "Coral"
        case .violet: return "Violet"
        case .ocean: return "Ocean"
        case .teal: return "Teal"
        case .lime: return "Lime"
        case .silver: return "Silver Screen"
        }
    }

    public var color: Color {
        switch self {
        case .gold: return Color(red: 0.97, green: 0.73, blue: 0.27)
        case .crimson: return Color(red: 0.93, green: 0.27, blue: 0.33)
        case .coral: return Color(red: 1.00, green: 0.50, blue: 0.40)
        case .violet: return Color(red: 0.66, green: 0.46, blue: 1.00)
        case .ocean: return Color(red: 0.30, green: 0.58, blue: 1.00)
        case .teal: return Color(red: 0.20, green: 0.80, blue: 0.75)
        case .lime: return Color(red: 0.62, green: 0.88, blue: 0.30)
        case .silver: return Color(red: 0.82, green: 0.84, blue: 0.88)
        }
    }

    /// Text/icon colour drawn on the accent.
    public var onColor: Color {
        switch self {
        case .crimson, .violet, .ocean: return .white
        default: return .black
        }
    }
}

@MainActor
@Observable
public final class Theme {
    public static let shared = Theme()

    public var accentChoice: AccentChoice {
        didSet { UserDefaults.standard.set(accentChoice.rawValue, forKey: "cinera.accent") }
    }

    /// Dark (Cinera's look), light, or following the system.
    public var appearance: AppearanceMode = AppearanceMode(rawValue: UserDefaults.standard.string(forKey: "cinera.appearance") ?? "") ?? .dark {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: "cinera.appearance")
            applyAppearance()
        }
    }

    /// Mac: sets the app-wide appearance (more reliable than a view's
    /// preferred scheme, and covers menus, panels and the Settings window).
    public func applyAppearance() {
        #if os(macOS)
        switch appearance {
        case .dark: NSApp?.appearance = NSAppearance(named: .darkAqua)
        case .light: NSApp?.appearance = NSAppearance(named: .aqua)
        case .system: NSApp?.appearance = nil
        }
        #endif
    }
    public var colorScheme: ColorScheme? {
        switch appearance { case .dark: .dark; case .light: .light; case .system: nil }
    }

    /// Colour-blind friendly colours (Accessibility).
    public var colorVision: ColorVision = ColorVision(rawValue: UserDefaults.standard.string(forKey: "cinera.colorVision") ?? "") ?? .standard {
        didSet { UserDefaults.standard.set(colorVision.rawValue, forKey: "cinera.colorVision") }
    }

    private init() {
        accentChoice = AccentChoice(rawValue: UserDefaults.standard.string(forKey: "cinera.accent") ?? "") ?? .gold
    }

    public func reload() {
        let v = AccentChoice(rawValue: UserDefaults.standard.string(forKey: "cinera.accent") ?? "") ?? .gold
        if v != accentChoice { accentChoice = v }
        let a = AppearanceMode(rawValue: UserDefaults.standard.string(forKey: "cinera.appearance") ?? "") ?? .dark
        if a != appearance { appearance = a }
        let c = ColorVision(rawValue: UserDefaults.standard.string(forKey: "cinera.colorVision") ?? "") ?? .standard
        if c != colorVision { colorVision = c }
    }

    /// Pro-only accents fall back to gold if Pro lapses.
    public var effective: AccentChoice {
        accentChoice == .gold || ProStore.shared.isPro ? accentChoice : .gold
    }

    /// The accent, deepened in light mode so text and icons in it stay
    /// readable on the pale background.
    public var accent: Color {
        let base = colorVision.accent ?? effective.color
        #if canImport(UIKit)
        let ui = UIColor(base)
        return Color(UIColor { t in
            guard t.userInterfaceStyle == .light else { return ui }
            var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            ui.getHue(&h, saturation: &sat, brightness: &b, alpha: &a)
            return UIColor(hue: h, saturation: min(1, sat * 1.1), brightness: b * 0.72, alpha: a)
        })
        #else
        let ns = NSColor(base)
        return Color(NSColor(name: nil) { app in
            guard app.bestMatch(from: [.aqua, .darkAqua]) == .aqua, let c = ns.usingColorSpace(.sRGB) else { return ns }
            return NSColor(hue: c.hueComponent, saturation: min(1, c.saturationComponent * 1.1),
                           brightness: c.brightnessComponent * 0.72, alpha: c.alphaComponent)
        })
        #endif
    }
    public var onAccent: Color {
        let dark = colorVision.accent == nil ? effective.onColor : .black
        // On the deeper light-mode accent, text reads better in white.
        return Color.adaptive(light: (1, 1, 1, 1), dark: dark == .white ? (1, 1, 1, 1) : (0, 0, 0, 1))
    }
}

public extension Color {
    @MainActor static var cineraAccent: Color { Theme.shared.accent }
    @MainActor static var onCineraAccent: Color { Theme.shared.onAccent }

    /// The base of every screen: near-black with a faint warm tint in dark
    /// mode, warm off-white in light mode.
    static let cineraBase = Color.adaptive(light: (0.955, 0.948, 0.935, 1), dark: (0.045, 0.043, 0.05, 1))
    static let cineraSurface = Color.adaptive(light: (0, 0, 0, 0.05), dark: (1, 1, 1, 0.06))
    @MainActor static var cineraStroke: Color {
        DisplayPreferences.shared.increaseContrast
            ? Color.adaptive(light: (0, 0, 0, 0.3), dark: (1, 1, 1, 0.3))
            : Color.adaptive(light: (0, 0, 0, 0.08), dark: (1, 1, 1, 0.08))
    }
    /// Side panels and sheets.
    static let cineraPanel = Color.adaptive(light: (0.985, 0.98, 0.97, 1), dark: (0.11, 0.11, 0.11, 1))
    /// Always dark: the shade behind text laid over artwork (hero banners),
    /// in light mode too.
    static let cineraHeroShade = Color(red: 0.045, green: 0.043, blue: 0.05)

    /// A colour that follows light and dark mode.
    static func adaptive(light: (Double, Double, Double, Double), dark: (Double, Double, Double, Double)) -> Color {
        #if canImport(UIKit)
        return Color(UIColor { t in
            let c = t.userInterfaceStyle == .light ? light : dark
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
        #else
        return Color(NSColor(name: nil) { a in
            let c = a.bestMatch(from: [.aqua, .darkAqua]) == .aqua ? light : dark
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
        #endif
    }
}

/// The app-wide backdrop: deep charcoal with a soft accent glow at the top.
public struct CineraBackground: View {
    public init() {}
    public var body: some View {
        ZStack {
            if PlayerPreferences.shared.isTrueBlack {
                Color.black
            } else {
                Color.cineraBase
                RadialGradient(colors: [Color.cineraAccent.opacity(0.10), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 700)
            }
        }
        .ignoresSafeArea()
    }
}

public extension View {
    /// Liquid Glass where available, ultra-thin material otherwise.
    @ViewBuilder
    func cineraGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.cineraStroke, lineWidth: 0.5))
        }
    }

    /// Section headers on home and detail pages.
    func sectionTitleStyle() -> some View {
        self.font(.title3.weight(.bold)).foregroundStyle(.primary)
    }
}

/// Colour vision settings: swap the accent (used for progress, selection
/// and buttons) for one that stays distinct for common colour blindness.
public enum ColorVision: String, CaseIterable, Identifiable, Sendable {
    case standard, redGreen, blueYellow, monochrome
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .standard: return "Standard"
        case .redGreen: return "Red–Green (Protanopia, Deuteranopia)"
        case .blueYellow: return "Blue–Yellow (Tritanopia)"
        case .monochrome: return "High Contrast"
        }
    }
    /// The accent to use instead of the chosen one (nil = keep it).
    public var accent: Color? {
        switch self {
        case .standard: return nil
        case .redGreen: return Color(red: 0.35, green: 0.68, blue: 1.0)    // sky blue: clear against orange warnings
        case .blueYellow: return Color(red: 1.0, green: 0.45, blue: 0.55)  // rose: clear against teal and blue
        case .monochrome: return .white
        }
    }
}

public enum AppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case dark, light, system
    public var id: String { rawValue }
    public var label: String {
        switch self { case .dark: "Dark"; case .light: "Light"; case .system: "Match System" }
    }
}
