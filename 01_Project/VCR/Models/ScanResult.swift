import Foundation

enum ScanStatus: String, Sendable {
    case healthy
    case warnings
    case errors
}

enum ScanEngine: String, Sendable {
    case avFoundation
    case ffmpeg
}

struct ScanResult: Identifiable, Sendable, Equatable {
    let id: UUID
    let fileID: UUID
    let status: ScanStatus
    let issues: [ScanIssue]
    let metadata: VideoMetadata?
    let scanDate: Date
    let duration: TimeInterval
    let engineUsed: ScanEngine
    let isRemuxFixable: Bool

    init(
        fileID: UUID,
        status: ScanStatus,
        issues: [ScanIssue],
        metadata: VideoMetadata?,
        duration: TimeInterval,
        engineUsed: ScanEngine,
        isRemuxFixable: Bool
    ) {
        self.id = UUID()
        self.fileID = fileID
        self.status = status
        self.issues = issues
        self.metadata = metadata
        self.scanDate = Date()
        self.duration = duration
        self.engineUsed = engineUsed
        self.isRemuxFixable = isRemuxFixable
    }
}
