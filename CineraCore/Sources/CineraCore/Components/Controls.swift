import SwiftUI
#if canImport(AppKit) && !canImport(UIKit)
import AppKit
#endif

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
            .scaleEffect(configuration.isPressed && !DisplayPreferences.shared.motionReduced ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

/// The app's icon (the one the user picked), for sign-in, setup, Pro
/// and Settings.
public struct AppGlyph: View {
    var size: CGFloat = 64
    public init(size: CGFloat = 64) { self.size = size }
    public var body: some View {
        icon
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.35), radius: size * 0.12, y: size * 0.04)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var icon: some View {
        #if canImport(UIKit)
        Image(AppIconChoice.saved.previewAsset, bundle: .main)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        #else
        // The Dock icon already has the Mac icon shape.
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .scaleEffect(1.2)   // Mac icons carry a transparent margin
        #endif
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

/// Paywall note when the Bolera Pro owner price applies.
public struct BoleraDiscountNote: View {
    let fullPrice: String?
    public init(fullPrice: String?) { self.fullPrice = fullPrice }
    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "gift.fill").foregroundStyle(Color.cineraAccent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Thanks for owning Bolera Pro").font(.subheadline.weight(.semibold))
                if let fullPrice {
                    (Text("Your price for Cinera Pro is discounted. Usually ") + Text(fullPrice).strikethrough() + Text("."))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Your price for Cinera Pro is discounted.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.cineraAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Giant Mushroom's other apps, linked from Settings.
public enum OtherApps {
    /// Bolera's App Store id (the number in its App Store link). Until it's
    /// set, the link searches the App Store for Bolera.
    public static let boleraAppStoreID: String? = "6774174898"

    public static var boleraURL: URL {
        if let id = boleraAppStoreID { return URL(string: "https://apps.apple.com/app/id\(id)")! }
        #if os(macOS)
        return URL(string: "macappstore://search.itunes.apple.com/WebObjects/MZSearch.woa/wa/search?q=Bolera%20Jellyfin")!
        #else
        return URL(string: "itms-apps://search.itunes.apple.com/WebObjects/MZSearch.woa/wa/search?media=software&term=Bolera%20Jellyfin")!
        #endif
    }
}

/// Settings row promoting Bolera, the music app for Jellyfin.
public struct BoleraPromoRow: View {
    @Environment(\.openURL) private var openURL
    public init() {}
    public var body: some View {
        Button { openURL(OtherApps.boleraURL) } label: {
            HStack(spacing: 14) {
                Image("BoleraIcon")
                    .resizable()
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 0.5))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bolera").font(.headline)
                    Text("Your Jellyfin music, beautifully played. From the makers of Cinera.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Bolera, music app for Jellyfin. Opens the App Store.")
    }
}

/// "Report a Problem": a new GitHub issue with app and system details filled in.
public enum ProblemReport {
    public static var url: URL {
        #if os(macOS)
        let os = "macOS " + ProcessInfo.processInfo.operatingSystemVersionString
        #else
        let os = "iOS " + ProcessInfo.processInfo.operatingSystemVersionString
        #endif
        let body = """
        **What happened?**


        **What did you expect?**


        **Steps to reproduce**
        1.

        ---
        Cinera \(AppIdentity.displayVersion) · \(os)
        """
        var c = URLComponents(string: "https://github.com/Sausagerolls/cinera/issues/new")!
        c.queryItems = [URLQueryItem(name: "body", value: body)]
        return c.url!
    }
}
