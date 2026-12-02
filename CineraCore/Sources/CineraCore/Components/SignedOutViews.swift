import SwiftUI

/// On the sign-in screen: watch what's downloaded without a server (for
/// when you're signed out and offline).
public struct WatchDownloadsButton: View {
    public init() {}
    public var body: some View {
        let n = DownloadManager.shared.playableCount
        if n > 0 && !Session.shared.isAuthenticated {
            Button { withAnimation { Session.shared.browseDownloads() } } label: {
                Label("Watch Your Downloads (\(n))", systemImage: "arrow.down.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .accessibilityHint("Watch downloaded films and episodes without signing in.")
        }
    }
}

/// While watching downloads signed out: a reminder, and the way back.
public struct SignedOutBanner: View {
    public init() {}
    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
            Text("Signed out \u{00B7} Downloads only").lineLimit(1)
            Button("Sign In") { withAnimation { Session.shared.stopBrowsingDownloads() } }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .font(.callout.weight(.semibold))
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        .padding(.top, 4)
    }
}
