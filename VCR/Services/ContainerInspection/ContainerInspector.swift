import Foundation

// MARK: - Protocol

/// A container-level inspector that reads binary file structure
/// and reports structural issues fixable by remux or transcode.
protocol ContainerInspector: Sendable {
    /// File extensions this inspector handles (lowercase, no dot).
    static var supportedExtensions: Set<String> { get }

    /// Quick check if this inspector can handle the file (extension, magic bytes, etc.).
    func canInspect(url: URL) -> Bool

    /// Run container-level inspection, returning a report of structural issues.
    func inspect(url: URL) async throws -> ContainerReport
}

// MARK: - Report

struct ContainerReport: Sendable {
    let containerType: String
    let issues: [ScanIssue]
    let isRemuxFixable: Bool

    static let empty = ContainerReport(
        containerType: "unknown",
        issues: [],
        isRemuxFixable: true
    )
}
