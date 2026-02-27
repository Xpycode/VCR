import Foundation

struct VideoFile: Identifiable, Hashable, Sendable {
    let id: UUID
    let url: URL
    let fileSize: Int64
    let modificationDate: Date?

    var fileName: String { url.lastPathComponent }
    var fileExtension: String { url.pathExtension.lowercased() }

    init(url: URL) {
        self.id = UUID()
        self.url = url
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        self.fileSize = attrs?[.size] as? Int64 ?? 0
        self.modificationDate = attrs?[.modificationDate] as? Date
    }
}
