import Foundation

enum IssueType: String, Sendable, CaseIterable {
    case decodeError
    case timestampGap
    case truncation
    case missingTrack
    case corruptHeader
    case unsupportedCodec
    case containerStructure
    case containerMetadata
    case bitstreamError
    case syncError
    case other
}

enum IssueSeverity: Int, Sendable, Comparable, CaseIterable {
    case info = 0
    case warning = 1
    case error = 2

    static func < (lhs: IssueSeverity, rhs: IssueSeverity) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct ScanIssue: Identifiable, Hashable, Sendable {
    let id: UUID
    let type: IssueType
    let severity: IssueSeverity
    let timestamp: Double?
    let frameNumber: Int?
    let description: String

    init(
        type: IssueType,
        severity: IssueSeverity,
        timestamp: Double? = nil,
        frameNumber: Int? = nil,
        description: String
    ) {
        self.id = UUID()
        self.type = type
        self.severity = severity
        self.timestamp = timestamp
        self.frameNumber = frameNumber
        self.description = description
    }
}
