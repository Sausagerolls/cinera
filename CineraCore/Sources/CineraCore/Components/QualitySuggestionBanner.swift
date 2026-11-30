import SwiftUI

/// Offers a lower quality after playback keeps stopping to load. Only a
/// suggestion: the quality changes when the user taps it.
public struct QualitySuggestionBanner: View {
    let controller: PlayerController

    public init(controller: PlayerController) { self.controller = controller }

    public var body: some View {
        if let b = controller.qualitySuggestion {
            HStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark").font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Playback keeps stopping to load").font(.subheadline.weight(.semibold))
                    Text("A lower quality may play smoothly on this connection.").font(.caption).foregroundStyle(.white.opacity(0.75))
                }
                Spacer(minLength: 8)
                Button("Not Now") { withAnimation { controller.dismissQualitySuggestion() } }
                    .buttonStyle(.plain)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
                Button("Use \(b.label)") { withAnimation { controller.acceptQualitySuggestion() } }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: 560)
            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
