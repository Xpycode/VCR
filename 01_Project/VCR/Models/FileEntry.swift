import Foundation

struct FileEntry: Identifiable, Sendable, Equatable {
    let id: UUID
    let file: VideoFile
    var scanResult: ScanResult?
    var scanProgress: ScanProgress?
    var isScanning: Bool
    var repairJobID: UUID?

    init(file: VideoFile) {
        self.id = file.id
        self.file = file
        self.isScanning = false
    }

    var statusLabel: String {
        if isScanning { return "Scanning..." }
        guard let result = scanResult else { return "Pending" }
        switch result.status {
        case .healthy: return "Clean"
        case .warnings: return "\(result.issues.count) warning(s)"
        case .errors: return "\(result.issues.count) error(s)"
        }
    }

    var issueCount: Int {
        scanResult?.issues.count ?? 0
    }

    var hasRepairableIssues: Bool {
        guard let result = scanResult else { return false }
        return result.status != .healthy
    }
}
