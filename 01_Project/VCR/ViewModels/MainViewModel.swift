import SwiftUI
import os

// MARK: - Output Mode

enum OutputMode: String, Sendable {
    case sameFolder
    case customFolder
}

// MARK: - Main View Model

@Observable
@MainActor
final class MainViewModel {

    // MARK: - File List State

    /// All file entries currently loaded in the app.
    private(set) var entries: [FileEntry] = []

    /// The currently selected file in the sidebar / file list.
    var selectedFileID: UUID?

    // MARK: - Scan State

    /// True while any file is actively being scanned.
    private(set) var isScanning: Bool = false

    /// When true, newly dropped files are scanned automatically.
    var autoScanEnabled: Bool = true

    // MARK: - Repair State

    /// The shared repair queue manager — UI binds directly to its published state.
    let repairQueue = RepairQueueManager()

    // MARK: - Settings

    /// Where repaired files are written.
    var outputMode: OutputMode = .sameFolder

    /// Custom output folder when `outputMode == .customFolder`.
    var customOutputFolder: URL?

    // MARK: - Alerts

    /// Non-nil if a required tool (ffmpeg/ffprobe) is missing. Shown as an alert.
    var toolError: String?

    // MARK: - Private

    private let scanCoordinator = ScanCoordinator()
    private var scanTasks: [UUID: Task<Void, Never>] = [:]
    private let logger = Logger(subsystem: "com.simkuznetsov.VCR", category: "MainViewModel")
    @ObservationIgnored
    private nonisolated(unsafe) var settingsObserver: (any NSObjectProtocol)?

    // MARK: - Init

    init() {
        // Hydrate settings from UserDefaults (written by SettingsView's @AppStorage)
        let defaults = UserDefaults.standard
        autoScanEnabled = defaults.object(forKey: "autoScanEnabled") as? Bool ?? true
        if let raw = defaults.string(forKey: "outputMode"),
           let mode = OutputMode(rawValue: raw) {
            outputMode = mode
        }
        if let path = defaults.string(forKey: "customOutputFolder"), !path.isEmpty {
            customOutputFolder = URL(fileURLWithPath: path)
        }

        // Register container inspectors with the scan coordinator.
        Task {
            await scanCoordinator.registerInspector(ISOBMFFInspector())
        }
        // Validate that ffmpeg/ffprobe are available.
        toolError = BundledToolResolver.shared.validateRequiredTools()

        // Observe UserDefaults changes (e.g. from Settings window)
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let defaults = UserDefaults.standard
                self.autoScanEnabled = defaults.object(forKey: "autoScanEnabled") as? Bool ?? true
                if let raw = defaults.string(forKey: "outputMode"),
                   let mode = OutputMode(rawValue: raw) {
                    self.outputMode = mode
                }
                if let path = defaults.string(forKey: "customOutputFolder"), !path.isEmpty {
                    self.customOutputFolder = URL(fileURLWithPath: path)
                } else if self.outputMode == .customFolder {
                    self.customOutputFolder = nil
                }
            }
        }
    }

    deinit {
        if let observer = settingsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - File Management

    /// Add files from URLs. Accepts a mix of individual files and folders.
    ///
    /// Folders are expanded recursively. Duplicates (by URL) are skipped.
    /// If `autoScanEnabled` is true, newly added files are scanned immediately.
    ///
    /// Edge cases handled up-front (no scan attempted):
    /// - 0-byte files
    /// - Unreadable files (permission errors)
    /// - Non-video files explicitly dropped (unsupported extension)
    func addFiles(urls: [URL]) {
        let expandResult = expandURLs(urls)
        var seenURLs = Set(entries.map(\.file.url))

        var newEntries: [FileEntry] = []
        var entriesToSkipScan: Set<UUID> = []

        // Handle non-video files that were explicitly dropped (not from folder expansion).
        for url in expandResult.rejected {
            guard !seenURLs.contains(url) else { continue }
            seenURLs.insert(url)
            let file = VideoFile(url: url)
            var entry = FileEntry(file: file)
            entry.scanResult = ScanResult(
                fileID: entry.id,
                status: .errors,
                issues: [ScanIssue(
                    type: .unsupportedCodec,
                    severity: .error,
                    description: "Not a recognized video format"
                )],
                metadata: nil,
                duration: 0,
                engineUsed: .avFoundation,
                isRemuxFixable: false
            )
            newEntries.append(entry)
            entriesToSkipScan.insert(entry.id)
        }

        for url in expandResult.accepted {
            guard !seenURLs.contains(url) else { continue }
            seenURLs.insert(url)
            let file = VideoFile(url: url)
            var entry = FileEntry(file: file)

            // Edge case: 0-byte files — mark with error immediately.
            if file.fileSize == 0 {
                entry.scanResult = ScanResult(
                    fileID: entry.id,
                    status: .errors,
                    issues: [ScanIssue(
                        type: .other,
                        severity: .error,
                        description: "Empty file (0 bytes)"
                    )],
                    metadata: nil,
                    duration: 0,
                    engineUsed: .avFoundation,
                    isRemuxFixable: false
                )
                newEntries.append(entry)
                entriesToSkipScan.insert(entry.id)
                continue
            }

            // Edge case: permission errors — mark with error immediately.
            if !FileManager.default.isReadableFile(atPath: url.path) {
                entry.scanResult = ScanResult(
                    fileID: entry.id,
                    status: .errors,
                    issues: [ScanIssue(
                        type: .other,
                        severity: .error,
                        description: "Cannot read file — check permissions"
                    )],
                    metadata: nil,
                    duration: 0,
                    engineUsed: .avFoundation,
                    isRemuxFixable: false
                )
                newEntries.append(entry)
                entriesToSkipScan.insert(entry.id)
                continue
            }

            newEntries.append(entry)
        }

        guard !newEntries.isEmpty else { return }

        entries.append(contentsOf: newEntries)
        logger.info("Added \(newEntries.count) file(s). Total: \(self.entries.count).")

        if autoScanEnabled {
            for entry in newEntries where !entriesToSkipScan.contains(entry.id) {
                scanEntry(id: entry.id)
            }
        }
    }

    /// Remove a single entry. Cancels any in-flight scan for it.
    func removeEntry(id: UUID) {
        cancelScan(id: id)
        entries.removeAll { $0.id == id }

        if selectedFileID == id {
            selectedFileID = nil
        }
        logger.info("Removed entry \(id).")
    }

    /// Remove all entries. Cancels every in-flight scan.
    func removeAllEntries() {
        cancelAllScans()
        entries.removeAll()
        selectedFileID = nil
        logger.info("Removed all entries.")
    }

    // MARK: - Scanning

    /// Scan all entries that do not yet have a scan result.
    func scanAllPending() {
        for entry in entries where entry.scanResult == nil && !entry.isScanning {
            scanEntry(id: entry.id)
        }
    }

    /// Start (or restart) scanning for a single entry.
    func scanEntry(id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            logger.warning("scanEntry: no entry with id \(id).")
            return
        }

        // Cancel any existing scan task for this entry.
        scanTasks[id]?.cancel()
        scanTasks[id] = nil

        // Reset scan state on the entry.
        entries[index].isScanning = true
        entries[index].scanResult = nil
        entries[index].scanProgress = nil
        updateIsScanning()

        let file = entries[index].file

        let task = Task { [weak self] in
            guard let self else { return }

            do {
                let result = try await self.scanCoordinator.scan(file: file) { progress in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        guard let idx = self.entries.firstIndex(where: { $0.id == id }) else { return }
                        self.entries[idx].scanProgress = progress
                    }
                }

                // Apply result.
                guard let idx = self.entries.firstIndex(where: { $0.id == id }) else { return }
                self.entries[idx].scanResult = result
                self.entries[idx].isScanning = false
                self.entries[idx].scanProgress = nil
                self.logger.info("Scan complete for \(file.fileName, privacy: .public): \(result.status.rawValue, privacy: .public)")

            } catch {
                guard let idx = self.entries.firstIndex(where: { $0.id == id }) else {
                    self.scanTasks.removeValue(forKey: id)
                    self.updateIsScanning()
                    return
                }

                if !Task.isCancelled {
                    // Build an error result so the UI knows something went wrong.
                    let errorResult = ScanResult(
                        fileID: id,
                        status: .errors,
                        issues: [
                            ScanIssue(
                                type: .other,
                                severity: .error,
                                description: "Scan failed: \(error.localizedDescription)"
                            )
                        ],
                        metadata: nil,
                        duration: 0,
                        engineUsed: .avFoundation,
                        isRemuxFixable: false
                    )
                    self.entries[idx].scanResult = errorResult
                    self.logger.error("Scan failed for \(file.fileName, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }

                // Always clean up, whether cancelled or failed
                self.entries[idx].isScanning = false
                self.entries[idx].scanProgress = nil
            }

            self.scanTasks.removeValue(forKey: id)
            self.updateIsScanning()
        }

        scanTasks[id] = task
    }

    /// Cancel the scan for a specific file.
    func cancelScan(id: UUID) {
        scanTasks[id]?.cancel()
        scanTasks.removeValue(forKey: id)

        if let index = entries.firstIndex(where: { $0.id == id }), entries[index].isScanning {
            entries[index].isScanning = false
            entries[index].scanProgress = nil
        }
        updateIsScanning()
    }

    /// Cancel all running scans.
    func cancelAllScans() {
        for (id, task) in scanTasks {
            task.cancel()
            if let index = entries.firstIndex(where: { $0.id == id }) {
                entries[index].isScanning = false
                entries[index].scanProgress = nil
            }
        }
        scanTasks.removeAll()
        updateIsScanning()
    }

    // MARK: - Repair

    /// Queue a single file for repair using the given strategy.
    func queueRepair(for entryID: UUID, strategy: RepairStrategy = .remux) {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else {
            logger.warning("queueRepair: no entry with id \(entryID).")
            return
        }

        let entry = entries[index]

        // Don't queue if a repair job already exists for this entry.
        guard entry.repairJobID == nil else {
            logger.info("queueRepair: entry \(entryID) already has a repair job.")
            return
        }

        let output = outputURL(for: entry.file.url)
        let job = RepairJob(
            fileID: entry.id,
            sourceURL: entry.file.url,
            outputURL: output,
            strategy: strategy
        )

        repairQueue.addJob(job)
        entries[index].repairJobID = job.id
        logger.info("Queued repair for \(entry.file.fileName, privacy: .public) → \(output.lastPathComponent, privacy: .public)")
    }

    /// Queue all files that have repairable issues and no existing repair job.
    func queueAllRepairs() {
        for entry in entries {
            guard entry.hasRepairableIssues, entry.repairJobID == nil else { continue }

            // Use remux when the scan says it can be remux-fixed; otherwise transcode.
            let strategy: RepairStrategy
            if entry.scanResult?.isRemuxFixable == true {
                strategy = .remux
            } else {
                strategy = .transcode
            }

            queueRepair(for: entry.id, strategy: strategy)
        }
    }

    /// Start processing the repair queue.
    func startRepairs() {
        repairQueue.startProcessing()
    }

    /// Look up the live repair job for an entry from the queue.
    func repairJob(for entry: FileEntry) -> RepairJob? {
        guard let jobID = entry.repairJobID else { return nil }
        return repairQueue.queue.first { $0.id == jobID }
    }

    // MARK: - Computed Properties

    /// The currently selected file entry, if any.
    var selectedEntry: FileEntry? {
        entries.first { $0.id == selectedFileID }
    }

    /// Human-readable scan progress summary for the toolbar / status bar.
    var scanProgress: String {
        let scanning = entries.filter(\.isScanning).count
        let done = entries.filter { $0.scanResult != nil }.count
        return "\(done)/\(entries.count) scanned" + (scanning > 0 ? " (\(scanning) active)" : "")
    }

    /// Total number of issues across all scanned files.
    var totalIssueCount: Int {
        entries.compactMap(\.scanResult).reduce(0) { $0 + $1.issues.count }
    }

    // MARK: - Output URL Generation

    /// Computes the output URL for a repaired file.
    ///
    /// For `.sameFolder`: inserts `_repaired` before the extension, auto-incrementing
    /// if the file already exists (e.g. `video_repaired_1.mp4`).
    ///
    /// For `.customFolder`: same naming scheme, placed in the custom folder.
    private func outputURL(for source: URL) -> URL {
        let ext = source.pathExtension
        let baseName = source.deletingPathExtension().lastPathComponent

        let folder: URL
        switch outputMode {
        case .sameFolder:
            folder = source.deletingLastPathComponent()
        case .customFolder:
            folder = customOutputFolder ?? source.deletingLastPathComponent()
        }

        // Collect URLs already reserved by in-flight repair jobs
        let reservedURLs = Set(repairQueue.queue.map(\.outputURL))

        // Try _repaired first, then _repaired_1, _repaired_2, ...
        let candidate = folder.appendingPathComponent("\(baseName)_repaired.\(ext)")
        if !FileManager.default.fileExists(atPath: candidate.path) && !reservedURLs.contains(candidate) {
            return candidate
        }

        var counter = 1
        while counter <= 100 {
            let numbered = folder.appendingPathComponent("\(baseName)_repaired_\(counter).\(ext)")
            if !FileManager.default.fileExists(atPath: numbered.path) && !reservedURLs.contains(numbered) {
                return numbered
            }
            counter += 1
        }

        // Exhausted 100 attempts — return the last candidate and let ffmpeg
        // either overwrite or fail. This avoids an infinite loop.
        logger.warning("Output filename collision: exhausted 100 suffixes for \(baseName, privacy: .public).\(ext, privacy: .public)")
        return folder.appendingPathComponent("\(baseName)_repaired_100.\(ext)")
    }

    // MARK: - Helpers

    /// Result of expanding dropped URLs into video files.
    private struct ExpandResult {
        /// Video file URLs that passed the supported-extension filter.
        var accepted: [URL]
        /// Individual (non-folder) file URLs whose extension is not in `supportedExtensions`.
        /// Only files explicitly dropped by the user appear here — files discovered
        /// inside folders are silently skipped.
        var rejected: [URL]
    }

    /// Recursively expands folder URLs into individual video file URLs.
    /// Filters to `supportedExtensions`. Individual file URLs are passed through
    /// if they have a supported extension; those with unsupported extensions are
    /// returned in `rejected` so the caller can surface an error to the user.
    private func expandURLs(_ urls: [URL]) -> ExpandResult {
        let fm = FileManager.default
        var accepted: [URL] = []
        var rejected: [URL] = []

        for url in urls {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }

            if isDirectory.boolValue {
                // Recursively enumerate the folder.
                guard let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) else { continue }

                for case let fileURL as URL in enumerator {
                    guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]),
                          values.isRegularFile == true else { continue }
                    if Self.supportedExtensions.contains(fileURL.pathExtension.lowercased()) {
                        accepted.append(fileURL)
                    }
                    // Files from folder expansion with unsupported extensions are
                    // silently skipped (not added to rejected).
                }
            } else {
                // Individual file — check extension.
                if Self.supportedExtensions.contains(url.pathExtension.lowercased()) {
                    accepted.append(url)
                } else {
                    // Explicitly dropped file with unsupported extension.
                    rejected.append(url)
                }
            }
        }

        return ExpandResult(accepted: accepted, rejected: rejected)
    }

    /// Recomputes the aggregate `isScanning` flag from individual entry states.
    private func updateIsScanning() {
        isScanning = entries.contains(where: \.isScanning)
    }

    // MARK: - Supported Extensions

    private static let supportedExtensions: Set<String> = [
        "mp4", "mov", "m4v", "m4a",
        "mkv", "avi", "webm", "flv",
        "wmv", "ts", "mts", "vob",
        "ogv", "ogg"
    ]
}
