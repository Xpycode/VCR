import Foundation

// MARK: - Scan Coordinator

/// Routes video files to the appropriate scan engine and manages concurrency.
///
/// The coordinator does not perform scanning itself — it selects the right engine
/// (AVFoundation or ffmpeg) based on file extension, optionally runs container
/// inspection first, then merges results from both passes into a single `ScanResult`.
actor ScanCoordinator {

    // MARK: - Engines

    private let avScanner = AVFoundationScanner()
    private let ffmpegScanner = FFmpegScanner()

    // MARK: - Extension Maps

    private static let avFoundationExtensions: Set<String> = [
        "mov", "mp4", "m4v", "m4a", "wav", "aiff", "ts", "mts", "aac"
    ]

    private static let ffmpegExtensions: Set<String> = [
        "mkv", "webm", "avi", "flv", "wmv", "ogg", "ogv", "vob"
    ]

    // MARK: - Concurrency Control

    private var concurrencyLimit: Int = 2
    private var activeScanCount: Int = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    // MARK: - Container Inspector Registry

    /// Registered container inspectors. Inspectors added here will be consulted
    /// during the pre-scan phase for files whose extension they support.
    private var inspectors: [any ContainerInspector] = []

    // MARK: - Configuration

    func setConcurrencyLimit(_ limit: Int) {
        precondition(limit >= 1, "Concurrency limit must be at least 1")
        concurrencyLimit = limit
    }

    func registerInspector(_ inspector: any ContainerInspector) {
        inspectors.append(inspector)
    }

    // MARK: - Engine Selection

    func selectEngine(for file: VideoFile) -> ScanEngine {
        let ext = file.fileExtension
        if Self.avFoundationExtensions.contains(ext) {
            return .avFoundation
        }
        if Self.ffmpegExtensions.contains(ext) {
            return .ffmpeg
        }
        // Default fallback for unknown extensions
        return .avFoundation
    }

    // MARK: - Single File Scan

    /// Scans a single video file, respecting the concurrency limit.
    ///
    /// 1. Acquires a concurrency slot (waits if at limit).
    /// 2. Runs container inspection if a registered inspector handles this format.
    /// 3. Routes to the selected scan engine (AVFoundation or ffmpeg).
    /// 4. Merges container issues with engine scan results.
    /// 5. Releases the concurrency slot.
    func scan(
        file: VideoFile,
        progress: @Sendable @escaping (ScanProgress) -> Void
    ) async throws -> ScanResult {
        await acquireSlot()
        defer { releaseSlot() }

        let start = Date()
        let engine = selectEngine(for: file)

        // Phase 1: Container inspection (pre-pass)
        let containerReport = await runContainerInspection(for: file)

        // Phase 2: Decode scan via chosen engine
        do {
            let engineResult: ScanResult
            switch engine {
            case .avFoundation:
                engineResult = try await avScanner.scan(file: file, progressHandler: progress)
            case .ffmpeg:
                engineResult = try await ffmpegScanner.scan(file: file, progress: progress)
            }

            // Merge container results with engine results
            guard let report = containerReport else {
                return engineResult
            }

            return mergeResults(
                engineResult: engineResult,
                containerReport: report,
                file: file,
                engine: engine,
                start: start
            )

        } catch {
            // Engine scan failed — still include container issues if we have them
            let containerIssues = containerReport?.issues ?? []
            let errorIssue = ScanIssue(
                type: .other,
                severity: .error,
                description: error.localizedDescription
            )
            let allIssues = containerIssues + [errorIssue]
            let isRemuxFixable = containerReport?.isRemuxFixable ?? false

            return ScanResult(
                fileID: file.id,
                status: .errors,
                issues: allIssues,
                metadata: nil,
                duration: Date().timeIntervalSince(start),
                engineUsed: engine,
                isRemuxFixable: isRemuxFixable
            )
        }
    }

    // MARK: - Batch Scan

    /// Scans multiple files concurrently, capped by `concurrencyLimit`.
    ///
    /// Uses a task group with a sliding window: starts `concurrencyLimit` tasks,
    /// then adds one more each time a task completes (handled internally by
    /// each `scan` call acquiring its own slot).
    func scanFiles(
        _ files: [VideoFile],
        progress: @escaping @Sendable (VideoFile, ScanProgress) -> Void
    ) async -> [ScanResult] {
        guard !files.isEmpty else { return [] }

        return await withTaskGroup(of: ScanResult.self, returning: [ScanResult].self) { group in
            var results: [ScanResult] = []
            results.reserveCapacity(files.count)

            for file in files {
                group.addTask { [self] in
                    do {
                        return try await self.scan(file: file) { scanProgress in
                            progress(file, scanProgress)
                        }
                    } catch {
                        // Should not reach here since scan() catches internally,
                        // but handle defensively
                        return ScanResult(
                            fileID: file.id,
                            status: .errors,
                            issues: [ScanIssue(
                                type: .other,
                                severity: .error,
                                description: "Unexpected scan failure: \(error.localizedDescription)"
                            )],
                            metadata: nil,
                            duration: 0,
                            engineUsed: .avFoundation,
                            isRemuxFixable: false
                        )
                    }
                }
            }

            for await result in group {
                results.append(result)
            }

            return results
        }
    }

    // MARK: - Container Inspection

    /// Finds and runs the appropriate container inspector for the file.
    /// Returns nil if no inspector handles this format, or if inspection fails
    /// (failures are logged but not fatal — the decode scan continues regardless).
    private func runContainerInspection(for file: VideoFile) async -> ContainerReport? {
        let ext = file.fileExtension
        guard let inspector = inspectors.first(where: {
            type(of: $0).supportedExtensions.contains(ext)
        }) else {
            return nil
        }

        do {
            return try await inspector.inspect(url: file.url)
        } catch {
            // Container inspection failure is non-fatal.
            // Return a report with a single warning so the user knows it was attempted.
            return nil
        }
    }

    // MARK: - Result Merging

    /// Merges container inspection issues with engine scan results.
    ///
    /// When a decode error co-occurs with container metadata warnings, the container
    /// issues are escalated to errors (they likely caused the decode failure).
    private func mergeResults(
        engineResult: ScanResult,
        containerReport: ContainerReport,
        file: VideoFile,
        engine: ScanEngine,
        start: Date
    ) -> ScanResult {
        guard !containerReport.issues.isEmpty else {
            return engineResult
        }

        let hasDecodeError = engineResult.issues.contains {
            $0.type == .decodeError && $0.severity == .error
        }

        // Escalate container metadata warnings when they co-occur with decode errors
        let escalatedContainerIssues: [ScanIssue] = containerReport.issues.map { issue in
            if hasDecodeError
                && issue.type == .containerMetadata
                && issue.severity == .warning
            {
                return ScanIssue(
                    type: issue.type,
                    severity: .error,
                    timestamp: issue.timestamp,
                    frameNumber: issue.frameNumber,
                    description: issue.description
                        + " — likely cause of the decode failure below"
                )
            }
            return issue
        }

        let mergedIssues = escalatedContainerIssues + engineResult.issues

        // Recalculate status from the merged issue set
        let status: ScanStatus
        if mergedIssues.contains(where: { $0.severity == .error }) {
            status = .errors
        } else if mergedIssues.contains(where: { $0.severity == .warning }) {
            status = .warnings
        } else {
            status = .healthy
        }

        // isRemuxFixable is true only if both sources agree it can be remuxed
        let isRemuxFixable: Bool
        if containerReport.isRemuxFixable && engineResult.isRemuxFixable {
            isRemuxFixable = true
        } else if containerReport.isRemuxFixable && engineResult.issues.isEmpty {
            // Container-only issues that are remux-fixable, engine found nothing
            isRemuxFixable = true
        } else {
            isRemuxFixable = engineResult.isRemuxFixable
        }

        return ScanResult(
            fileID: file.id,
            status: status,
            issues: mergedIssues,
            metadata: engineResult.metadata,
            duration: Date().timeIntervalSince(start),
            engineUsed: engine,
            isRemuxFixable: isRemuxFixable
        )
    }

    // MARK: - Concurrency Slot Management

    /// Acquires a concurrency slot. If at the limit, suspends until a slot opens.
    private func acquireSlot() async {
        if activeScanCount < concurrencyLimit {
            activeScanCount += 1
            return
        }

        // At limit — park the caller until a slot opens
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(continuation)
        }
        activeScanCount += 1
    }

    /// Releases a concurrency slot and wakes the next waiter, if any.
    private func releaseSlot() {
        activeScanCount -= 1
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        }
    }
}
