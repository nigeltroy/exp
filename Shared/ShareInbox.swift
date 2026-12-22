import Foundation

/// A small queue in the App Group container. The share extension writes to it; the app reads and empties it.
nonisolated enum ShareInbox {
    static let appGroup = "group.com.nigeltroy.exp"

    struct Item: Codable, Sendable, Identifiable {
        var id: UUID
        var createdAt: Date
        var imageFile: String?
        var text: String?
        var url: URL?
    }

    static var directory: URL? {
        var container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
        #if DEBUG
        // Unsigned CI builds have no App Group; UI tests seed the inbox in the app's own Library instead.
        if container == nil, ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-uitest.") }) {
            container = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
        }
        #endif
        guard let container else { return nil }
        let url = container.appending(path: "Inbox", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Queues one shared item. Images are stored as JPEG next to a JSON manifest.
    static func save(imageJPEG: Data?, text: String?, url: URL?) throws {
        guard let directory else { throw CocoaError(.fileNoSuchFile) }
        let id = UUID()
        var imageFile: String?
        if let imageJPEG {
            let name = "\(id.uuidString).jpg"
            try imageJPEG.write(to: directory.appending(path: name), options: .atomic)
            imageFile = name
        }
        let item = Item(id: id, createdAt: .now, imageFile: imageFile, text: text, url: url)
        let data = try JSONEncoder().encode(item)
        try data.write(to: directory.appending(path: "\(id.uuidString).json"), options: .atomic)
    }

    /// Items waiting to be read, oldest first.
    static func pending() -> [Item] {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return [] }
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Item.self, from: Data(contentsOf: $0)) }
            .sorted { $0.createdAt < $1.createdAt }
    }

    static func imageData(for item: Item) -> Data? {
        guard let directory, let file = item.imageFile else { return nil }
        return try? Data(contentsOf: directory.appending(path: file))
    }

    enum Kind { case photo, link, text }

    /// A picture ("Shared photo"), else a link ("Shared link"), else plain text ("Shared text").
    static func kind(_ item: Item) -> Kind {
        if item.imageFile != nil { return .photo }
        return item.url != nil ? .link : .text
    }

    static func remove(_ item: Item) {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory.appending(path: "\(item.id.uuidString).json"))
        if let file = item.imageFile {
            try? FileManager.default.removeItem(at: directory.appending(path: file))
        }
    }
}
