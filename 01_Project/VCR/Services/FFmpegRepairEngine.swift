import Foundation

// MARK: - Repair Errors

enum RepairError: LocalizedError {
    case ffmpegNotFound
    case repairFailed(String)
    case cancelled
    case insufficientDiskSpace(required: Int64, available: Int64)
    case sourceFileNotFound

    var errorDescription: String? {
        switch self {
        case .ffmpegNotFound:
            return "FFmpeg binary not found. Ensure ffmpeg is bundled in the app or installed via Homebrew."
        case .repairFailed(let message):
            return "Repair failed: \(message)"
        case .cancelled:
            return "Repair was cancelled."
        case .insufficientDiskSpace(let required, let available):
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            let reqStr = formatter.string(fromByteCount: required)
            let availStr = formatter.string(fromByteCount: available)
            return "Insufficient disk space. Required: \(reqStr), available: \(availStr)."
        case .sourceFileNotFound:
            return "Source file not found or is not accessible."
        }
    }
}

// MARK: - FFmpeg Repair Engine

/// Executes FFmpeg-based video repair operations (remux, transcode, cut).
///
/// This is a `final class` marked `@unchecked Sendable` rather than an actor because
/// it holds a `Process?` reference that requires `NSLock`-guarded mutation. The lock
/// protects both `currentProcess` and the `_isCancelling` flag, which are read/written
/// from the caller's async context and from the process termination handler simultaneously.
final class FFmpegRepairEngine: @unchecked Sendable {

    // MARK: - Types

    /// Progress callback: (fraction 0.0–1.0, human-readable status message)
    typealias ProgressHandler = @Sendable (Double, String) -> Void

    // MARK: - Properties

    private let processLock = NSLock()
    private var currentProcess: Process?
    private var _isCancelling = false
    private let toolResolver = BundledToolResolver.shared

    /// Thread-safe access to the cancellation flag.
    private var isCancelling: Bool {
        get { processLock.withLock { _isCancelling } }
        set { processLock.withLock { _isCancelling = newValue } }
    }

    // MARK: - Public API

    /// Repairs a video file according to the job's strategy.
    ///
    /// - Parameters:
    ///   - job: Describes the source, output, and repair strategy.
    ///   - duration: Known duration of the source file in seconds. Used for progress calculation.
    ///              Pass `nil` if unknown — progress will be indeterminate.
    ///   - progress: Called on a background thread with (fraction, status message).
    func repair(
        job: RepairJob,
        duration: TimeInterval?,
        progress: @escaping ProgressHandler
    ) async throws {
        // Reset state for this run
        isCancelling = false
        processLock.withLock { currentProcess = nil }

        // Resolve ffmpeg binary
        guard let ffmpegURL = toolResolver.path(for: .ffmpeg) else {
            throw RepairError.ffmpegNotFound
        }

        // Validate source file exists
        guard FileManager.default.fileExists(atPath: job.sourceURL.path) else {
            throw RepairError.sourceFileNotFound
        }

        // Check disk space
        try checkDiskSpace(source: job.sourceURL, output: job.outputURL)

        // Build arguments based on strategy
        let arguments = buildArguments(for: job)

        // Run ffmpeg
        try await runFFmpeg(
            at: ffmpegURL,
            arguments: arguments,
            duration: duration,
            progress: progress
        )
    }

    /// Cancels the currently-running repair process.
    ///
    /// Sends `SIGTERM` via `Process.terminate()`. Does **not** use `kill(-pgid)`,
    /// which would terminate the host app since FFmpeg inherits our process group.
    func cancel() {
        processLock.lock()
        _isCancelling = true
        let process = currentProcess
        processLock.unlock()

        if let process, process.isRunning {
            process.terminate()
        }
    }

    // MARK: - Argument Building

    func buildArguments(for job: RepairJob) -> [String] {
        var args: [String] = []

        // Global flags
        args.append(contentsOf: ["-y"]) // overwrite output without asking

        // Input
        args.append(contentsOf: ["-i", job.sourceURL.path])

        switch job.strategy {
        case .remux:
            // Stream copy — no re-encoding, very fast
            args.append(contentsOf: ["-c", "copy"])
            // Move moov atom to front (fixes moov-after-mdata corruption)
            args.append(contentsOf: ["-movflags", "+faststart"])

        case .transcode:
            // Full re-encode with sensible defaults
            // Video: H.264 at CRF 18 (visually lossless), medium preset
            args.append(contentsOf: ["-c:v", "libx264", "-crf", "18", "-preset", "medium"])
            // Audio: AAC at 192k
            args.append(contentsOf: ["-c:a", "aac", "-b:a", "192k"])
            args.append(contentsOf: ["-movflags", "+faststart"])

        case .cut:
            // Stream copy, skipping corrupt regions.
            // The -err_detect ignore_err flag allows ffmpeg to skip over
            // damaged sections instead of aborting.
            args.append(contentsOf: ["-err_detect", "ignore_err"])
            args.append(contentsOf: ["-c", "copy"])
            args.append(contentsOf: ["-movflags", "+faststart"])
        }

        // Output
        args.append(job.outputURL.path)

        return args
    }

    // MARK: - Disk Space Check

    private func checkDiskSpace(source: URL, output: URL) throws {
        let fileManager = FileManager.default

        // Get source file size
        guard let attrs = try? fileManager.attributesOfItem(atPath: source.path),
              let fileSize = attrs[.size] as? Int64 else {
            // If we can't determine size, skip the check rather than block repair
            return
        }

        // 10% safety margin
        let requiredSpace = Int64(Double(fileSize) * 1.1)

        // Get available space at the output directory
        let outputDir = output.deletingLastPathComponent()
        guard let resourceValues = try? outputDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let availableSpace = resourceValues.volumeAvailableCapacityForImportantUsage else {
            // If we can't determine available space, skip the check
            return
        }

        if availableSpace < requiredSpace {
            throw RepairError.insufficientDiskSpace(required: requiredSpace, available: availableSpace)
        }
    }

    // MARK: - Process Execution

    /// Thread-safe collector for FFmpeg stderr output.
    ///
    /// Marked `@unchecked Sendable` because all mutable state is protected by `NSLock`.
    /// Uses an array of string parts to avoid O(n^2) concatenation during long conversions.
    private final class OutputCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var parts: [String] = []
        private var lastProgressUpdate = Date.distantPast

        /// Maximum frequency for progress updates (10 updates/sec).
        private let throttleInterval: TimeInterval = 0.1

        init() {
            parts.reserveCapacity(512)
        }

        func append(_ string: String) {
            lock.lock()
            parts.append(string)
            lock.unlock()
        }

        var output: String {
            lock.lock()
            defer { lock.unlock() }
            return parts.joined()
        }

        /// Returns `true` if enough time has elapsed since the last progress report.
        func shouldUpdateProgress() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            let now = Date()
            guard now.timeIntervalSince(lastProgressUpdate) >= throttleInterval else {
                return false
            }
            lastProgressUpdate = now
            return true
        }
    }

    /// Runs FFmpeg as a subprocess and bridges completion to async/await.
    ///
    /// Real-time stderr is parsed for `time=HH:MM:SS.ss` progress output.
    /// The continuation is resumed exactly once from the `terminationHandler`.
    private func runFFmpeg(
        at ffmpegURL: URL,
        arguments: [String],
        duration: TimeInterval?,
        progress: @escaping ProgressHandler
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = ffmpegURL
            process.arguments = arguments

            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = errorPipe

            let errorCollector = OutputCollector()

            // FFmpeg writes progress to stderr. Parse it in real-time.
            errorPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty,
                      let str = String(data: data, encoding: .utf8),
                      !str.isEmpty else { return }

                errorCollector.append(str)

                // Only compute and report progress at the throttle rate
                guard errorCollector.shouldUpdateProgress() else { return }

                if let currentTime = Self.parseTime(from: str) {
                    let fraction: Double
                    let statusMessage: String

                    if let duration, duration > 0 {
                        fraction = min(max(currentTime / duration, 0.0), 0.99)
                        statusMessage = String(
                            format: "Repairing… %.0f%% (%@ / %@)",
                            fraction * 100,
                            Self.formatTime(currentTime),
                            Self.formatTime(duration)
                        )
                    } else {
                        // Unknown total duration — report elapsed time without a fraction
                        fraction = 0.0
                        statusMessage = "Repairing… \(Self.formatTime(currentTime))"
                    }

                    progress(fraction, statusMessage)
                }
            }

            // Store reference for cancellation BEFORE setting terminationHandler
            self.processLock.lock()
            self.currentProcess = process
            self.processLock.unlock()

            process.terminationHandler = { [weak self] proc in
                // Clean up readability handlers immediately to prevent further callbacks
                outputPipe.fileHandleForReading.readabilityHandler = nil
                errorPipe.fileHandleForReading.readabilityHandler = nil

                // Clear process reference
                self?.processLock.lock()
                self?.currentProcess = nil
                self?.processLock.unlock()

                let wasCancelled = self?.isCancelling ?? false

                if proc.terminationStatus == 0 {
                    continuation.resume()
                } else if wasCancelled {
                    continuation.resume(throwing: RepairError.cancelled)
                } else {
                    let stderr = errorCollector.output
                    // Extract the last meaningful line from stderr for the error message
                    let lastLines = stderr
                        .components(separatedBy: .newlines)
                        .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                        .suffix(3)
                        .joined(separator: "\n")
                    let message = lastLines.isEmpty ? "FFmpeg exited with code \(proc.terminationStatus)" : lastLines
                    continuation.resume(throwing: RepairError.repairFailed(message))
                }
            }

            do {
                try process.run()
            } catch {
                // Clean up handlers if process fails to launch
                outputPipe.fileHandleForReading.readabilityHandler = nil
                errorPipe.fileHandleForReading.readabilityHandler = nil
                self.processLock.lock()
                self.currentProcess = nil
                self.processLock.unlock()
                continuation.resume(throwing: RepairError.repairFailed(error.localizedDescription))
            }
        }
    }

    // MARK: - Time Parsing

    /// Parses FFmpeg's `time=HH:MM:SS.ss` progress field from a stderr chunk.
    ///
    /// FFmpeg emits lines like:
    /// ```
    /// frame=  123 fps= 24.5 q=28.0 size=   1234kB time=00:01:23.45 bitrate= 123.4kbits/s speed=12.3x
    /// ```
    /// We extract the last occurrence of `time=` in the chunk to get the most recent position.
    static func parseTime(from output: String) -> TimeInterval? {
        // Find the last time= in the chunk (chunks may contain multiple progress lines)
        guard let range = output.range(
            of: #"time=\s*(\d{2}):(\d{2}):(\d{2}\.\d+)"#,
            options: [.regularExpression, .backwards]
        ) else {
            return nil
        }

        let match = String(output[range])
        // Strip "time=" prefix and optional whitespace
        let timeString = match
            .replacingOccurrences(of: "time=", with: "")
            .trimmingCharacters(in: .whitespaces)

        return timeIntervalFromFFmpegTime(timeString)
    }

    /// Converts "HH:MM:SS.ss" to `TimeInterval`.
    static func timeIntervalFromFFmpegTime(_ string: String) -> TimeInterval? {
        let parts = string.split(separator: ":")
        guard parts.count == 3,
              let hours = Double(parts[0]),
              let minutes = Double(parts[1]),
              let seconds = Double(parts[2]) else {
            return nil
        }
        let total = hours * 3600 + minutes * 60 + seconds
        // FFmpeg sometimes emits negative times during probing; ignore those
        return total >= 0 ? total : nil
    }

    /// Formats seconds as "HH:MM:SS".
    static func formatTime(_ interval: TimeInterval) -> String {
        let totalSeconds = Int(interval)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}
