import SwiftUI

/// Banner artwork for hero areas (home carousel, film and show pages).
///
/// The picture fades out into the page itself, so it blends with the light
/// or dark background without a hard edge, and a soft dark shade sits behind
/// the bottom-left text so the white title, details and buttons over it stay
/// readable in either mode. Put the text block on top with
/// `.environment(\.colorScheme, .dark)`.
public struct HeroBackdrop: View {
    let url: URL?
    let fadeStart: CGFloat
    let topShade: Bool

    public init(_ url: URL?, fadeStart: CGFloat = 0.62, topShade: Bool = true) {
        self.url = url; self.fadeStart = fadeStart; self.topShade = topShade
    }

    public var body: some View {
        let k = DisplayPreferences.shared.increaseContrast ? 1.25 : 1.0
        ZStack {
            Color.clear
                .frame(minWidth: 0, maxWidth: .infinity)
                .overlay { ArtworkImage(url, maxPixel: 2600) }
                .clipped()
            // Behind the text: strongest bottom-left, gone by the middle.
            LinearGradient(stops: [
                .init(color: Color.cineraHeroShade.opacity(min(0.82 * k, 0.95)), location: 0),
                .init(color: Color.cineraHeroShade.opacity(0.45 * k), location: 0.4),
                .init(color: .clear, location: 0.72),
            ], startPoint: .leading, endPoint: .trailing)
            LinearGradient(stops: [
                .init(color: .clear, location: 0.3),
                .init(color: Color.cineraHeroShade.opacity(0.55 * k), location: 0.85),
            ], startPoint: .top, endPoint: .bottom)
            // Toolbar title and buttons over the top of the picture.
            if topShade {
                LinearGradient(colors: [Color.cineraBase.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 150)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .mask {
            // Fades into the page at the bottom.
            LinearGradient(stops: [
                .init(color: .black, location: 0),
                .init(color: .black, location: fadeStart),
                .init(color: .black.opacity(0.55), location: fadeStart + (1 - fadeStart) * 0.45),
                .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false)
    }
}
