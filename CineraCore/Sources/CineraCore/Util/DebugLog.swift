import Foundation

/// Small rolling log file users can export from Settings when reporting a
/// problem. No credentials or tokens are written.
public enum DebugLog {
    nonisolated(unsafe) private static let queue = DispatchQueue(label: "cinera.log")
    public static let url: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("Cinera-debug.log")
    }()
    nonisolated(unsafe) private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()

    public static func write(_ message: String) {
        let line = "\(formatter.string(from: Date())) \(message)\n"
        queue.async {
            let fm = FileManager.default
            if let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int), size > 1_000_000,
               let data = try? Data(contentsOf: url) {
                try? data.suffix(500_000).write(to: url)   // keep the newest half
            }
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }

    /// Log file with a header describing the app and device.
    @MainActor public static func exportURL() -> URL {
        let caps = DeviceCapabilities.current
        let header = """
        Cinera \(AppIdentity.displayVersion)
        Server: \(Session.shared.serverName ?? "-") (\(Session.shared.serverURL?.host ?? "-"))
        HEVC \(caps.hevc) AV1 \(caps.av1) HDR \(caps.hdrDisplay) DV \(caps.dolbyVision)
        Engine \(PlaybackSettings.shared.engine.rawValue) Wi-Fi \(PlaybackSettings.shared.wifiBitrate.label)
        ----

        """
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("Cinera-debug.log")
        let body = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (header + body).write(to: out, atomically: true, encoding: .utf8)
        return out
    }

    public static func clear() { try? FileManager.default.removeItem(at: url) }
}
