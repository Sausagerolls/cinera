import SwiftUI

/// Top of the Downloads page: space used (and the limit, if set) beside
/// the download controls: maximum space, current speed, a clear pause or
/// resume button, and a way to the full download settings.
public struct DownloadStoragePanel: View {
    let openSettings: () -> Void
    private var dl: DownloadManager { DownloadManager.shared }

    public init(openSettings: @escaping () -> Void) { self.openSettings = openSettings }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            // Side by side, both cards the height of the taller one.
            HStack(alignment: .top, spacing: 16) {
                storage(fill: true).frame(minWidth: 280, maxWidth: .infinity)
                controls(fill: true).frame(width: 300)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 12) {
                storage(fill: false)
                controls(fill: false)
            }
        }
    }

    // MARK: Storage

    private func storage(fill: Bool) -> some View {
        let used = dl.totalBytes
        let free = DownloadManager.availableBytes ?? 0
        let limit = dl.storageLimitGB > 0 ? Int64(dl.storageLimitGB) * 1_000_000_000 : nil
        // The bar spans the limit when there is one, otherwise the disk.
        let capacity = Double(limit ?? (used + free))
        return VStack(alignment: .leading, spacing: 10) {
            Label("Storage", systemImage: "internaldrive").font(.title2.weight(.bold))
            HStack(alignment: .firstTextBaseline) {
                Text(used.byteString)
                    .font(.title.weight(.bold).monospacedDigit())
                    .foregroundStyle(Color.cineraAccent)
                Text(limit.map { "of \($0.byteString) allowed" } ?? "used by downloads")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            Text("\(free.byteString) free on this device").font(.body).foregroundStyle(.secondary)
            if !dl.heldForSpace.isEmpty {
                Label("\(dl.heldForSpace.count) waiting for space", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
            }
            if fill { Spacer(minLength: 8) }
            // The bar along the bottom of the card.
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    Capsule().fill(Color.cineraAccent)
                        .frame(width: max(g.size.width * min(Double(used) / max(capacity, 1), 1), 8))
                }
            }
            .frame(height: 12)
            .accessibilityElement()
            .accessibilityLabel("\(Int(min(Double(used) / max(capacity, 1), 1) * 100)) percent used")
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading)
        .background(Color.cineraSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: Controls

    private func controls(fill: Bool) -> some View {
        let active = !dl.activeDownloads.isEmpty
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Maximum space")
                Spacer()
                Picker("Maximum space", selection: Binding(get: { dl.storageLimitGB }, set: { dl.storageLimitGB = $0 })) {
                    ForEach(DownloadManager.storageLimitChoices, id: \.self) { Text(DownloadManager.storageLimitLabel($0)).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            HStack {
                Text("Speed")
                Spacer()
                Text(speedText).monospacedDigit().foregroundStyle(.secondary)
            }
            Button {
                dl.allPaused ? dl.resumeAll() : dl.pauseAll()
            } label: {
                Label(dl.allPaused ? "Resume Downloads" : "Pause Downloads",
                      systemImage: dl.allPaused ? "play.fill" : "pause.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(dl.allPaused ? Color.cineraAccent : Color.orange)
            .controlSize(.large)
            .disabled(!active && !dl.allPaused)
            Button(action: openSettings) {
                Label("Download Settings", systemImage: "gearshape").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .font(.callout)
        .padding(16)
        .frame(maxHeight: fill ? .infinity : nil, alignment: .top)
        .background(Color.cineraSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var speedText: String {
        if dl.allPaused { return "Paused" }
        guard dl.activeDownloads.contains(where: { $0.state == .downloading }), dl.currentSpeed > 0 else {
            return dl.activeDownloads.isEmpty ? "Idle" : "Waiting"
        }
        return Int64(dl.currentSpeed).byteString + "/s"
    }
}
