import Foundation

/// What the widgets show, written by the app into the shared app-group
/// folder (with small thumbnails beside it) and read by the widgets.
struct WidgetSnapshot: Codable {
    struct Entry: Codable, Identifiable {
        var id: String
        var title: String
        var subtitle: String?
        /// 0…1 for something part-watched.
        var progress: Double?
        /// File name of the thumbnail in the images folder.
        var image: String?
        /// From Next Up rather than Continue Watching.
        var isNext: Bool
    }

    var updated: Date
    var signedIn: Bool
    var entries: [Entry]

    static let appGroup = "group.com.giantmushroom.cinera"

    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("Widgets", isDirectory: true)
    }

    static var file: URL? { folder?.appendingPathComponent("snapshot.json") }

    static func load() -> WidgetSnapshot? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try? d.decode(WidgetSnapshot.self, from: data)
    }

    func save() {
        guard let folder = Self.folder, let file = Self.file else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        if let data = try? e.encode(self) { try? data.write(to: file, options: .atomic) }
    }

    static func imageURL(_ name: String?) -> URL? {
        guard let name else { return nil }
        return folder?.appendingPathComponent(name)
    }
}
