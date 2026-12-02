import SwiftUI

/// "Retrying in 2 min (2 of 3) · The connection dropped." for a download
/// waiting on an automatic retry; nil otherwise.
public enum DownloadStatusText {
    @MainActor public static func retrying(_ r: DownloadRecord) -> String? {
        guard let info = DownloadManager.shared.retryInfo(r) else { return nil }
        let wait = info.at.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
        var s = "Retrying \(wait) (\(info.attempt) of \(DownloadManager.maxRetries))"
        if let why = r.lastError { s += " \u{00B7} " + why }
        return s
    }
}

/// Heading for the failed downloads, with a clear Retry All button.
public struct FailedDownloadsHeader: View {
    public init() {}
    public var body: some View {
        let failed = DownloadManager.shared.failedDownloads
        HStack(spacing: 10) {
            Label("\(failed.count) Failed", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .font(.headline)
            Spacer()
            Button {
                DownloadManager.shared.retryAllFailed()
            } label: {
                Label("Retry All", systemImage: "arrow.clockwise").font(.callout.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.cineraAccent)
            .controlSize(.small)
        }
        .textCase(nil)
    }
}
