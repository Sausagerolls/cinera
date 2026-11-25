import Foundation

/// Alternate app icons. Sunset is the default; the others are Pro.
public enum AppIconChoice: String, CaseIterable, Identifiable, Sendable {
    case sunset, midnight, aurora, ember, graphite

    public var id: String { rawValue }
    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// iOS alternate icon set name (nil = primary icon).
    public var alternateName: String? { self == .sunset ? nil : "AppIcon-\(title)" }
    /// Asset used to show the icon in the picker (iOS).
    public var previewAsset: String { "IconPreview-\(title)" }
    /// Asset used for the Dock icon (Mac).
    public var dockAsset: String { "DockIcon-\(title)" }

    public var requiresPro: Bool { self != .sunset }

    private static let key = "cinera.appIcon"

    public static var saved: AppIconChoice {
        get { AppIconChoice(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .sunset }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    public init(alternateName: String?) {
        self = AppIconChoice.allCases.first { $0.alternateName == alternateName } ?? .sunset
    }
}
