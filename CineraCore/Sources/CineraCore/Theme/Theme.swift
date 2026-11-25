import SwiftUI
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

    private init() {
        accentChoice = AccentChoice(rawValue: UserDefaults.standard.string(forKey: "cinera.accent") ?? "") ?? .gold
    }

    public func reload() {
        let v = AccentChoice(rawValue: UserDefaults.standard.string(forKey: "cinera.accent") ?? "") ?? .gold
        if v != accentChoice { accentChoice = v }
    }

    /// Pro-only accents fall back to gold if Pro lapses.
    public var effective: AccentChoice {
        accentChoice == .gold || ProStore.shared.isPro ? accentChoice : .gold
    }

    public var accent: Color { effective.color }
    public var onAccent: Color { effective.onColor }
}

public extension Color {
    @MainActor static var cineraAccent: Color { Theme.shared.accent }
    @MainActor static var onCineraAccent: Color { Theme.shared.onAccent }

    /// Near-black with a faint warm tint, the base of every screen.
    static let cineraBase = Color(red: 0.045, green: 0.043, blue: 0.05)
    static let cineraSurface = Color(white: 1, opacity: 0.06)
    static let cineraStroke = Color(white: 1, opacity: 0.08)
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
