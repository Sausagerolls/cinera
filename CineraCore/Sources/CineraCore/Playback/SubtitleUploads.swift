import Foundation

/// Subtitle files the user added that still need uploading to the server
/// (added offline, or the server was unreachable). Sent when back online.
@MainActor
public final class SubtitleUploads {
    public static let shared = SubtitleUploads()

    struct Pending: Codable {
        var itemId: String
        var fileName: String
        var upload: Body
    }

    /// Codable copy of the upload body.
    struct Body: Codable {
        var language: String
        var format: String
        var isForced: Bool
        var isHearingImpaired: Bool
        var data: String
    }

    private var pending: [Pending]
    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("pending-subtitle-uploads.json")
    }()
    private var flushing = false

    private init() {
        pending = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Pending].self, from: $0) } ?? []
    }

    public var count: Int { pending.count }

    /// Uploads now if possible, otherwise keeps it for later.
    /// Returns true when the server has it.
    @discardableResult
    public func upload(itemId: String, fileName: String, data: Data, format: String,
                       language: String, isForced: Bool, isHearingImpaired: Bool) async -> Result<Void, Error> {
        let body = Body(language: language, format: format, isForced: isForced,
                        isHearingImpaired: isHearingImpaired, data: data.base64EncodedString())
        do {
            try await send(itemId: itemId, body)
            DebugLog.write("[Subtitles] uploaded \(fileName) to \(itemId)")
            return .success(())
        } catch JellyfinError.http(let code) where code == 403 || code == 401 {
            return .failure(SubtitleUploadError.notAllowed)
        } catch {
            pending.append(Pending(itemId: itemId, fileName: fileName, upload: body))
            persist()
            DebugLog.write("[Subtitles] upload queued \(fileName): \(error.localizedDescription)")
            return .failure(SubtitleUploadError.queued)
        }
    }

    /// Called when Cinera is back online.
    public func flush() async {
        guard !flushing, !pending.isEmpty, Session.shared.client != nil, !Connectivity.shared.isOffline else { return }
        flushing = true
        defer { flushing = false }
        var left: [Pending] = []
        for p in pending {
            do {
                try await send(itemId: p.itemId, p.upload)
                DebugLog.write("[Subtitles] uploaded queued \(p.fileName)")
            } catch JellyfinError.http(let code) where code == 403 || code == 401 || code == 404 {
                DebugLog.write("[Subtitles] dropped queued \(p.fileName): HTTP \(code)")
            } catch {
                left.append(p)
            }
        }
        pending = left
        persist()
    }

    private func send(itemId: String, _ b: Body) async throws {
        guard let client = Session.shared.client, !Connectivity.shared.isOffline else { throw SubtitleUploadError.queued }
        try await client.uploadSubtitle(itemId: itemId, .init(language: b.language, format: b.format, isForced: b.isForced,
                                                             isHearingImpaired: b.isHearingImpaired, data: b.data))
    }

    private func persist() {
        if pending.isEmpty { try? FileManager.default.removeItem(at: url) }
        else if let data = try? JSONEncoder().encode(pending) { try? data.write(to: url, options: .atomic) }
    }
}

public enum SubtitleUploadError: LocalizedError {
    case notAllowed, queued
    public var errorDescription: String? {
        switch self {
        case .notAllowed: return "Your Jellyfin account isn't allowed to manage subtitles, so it wasn't uploaded. An administrator can turn on \u{201C}Allow subtitle management\u{201D} for you."
        case .queued: return "It will upload to your server when Cinera is next online."
        }
    }
}
