import Foundation
import CoreGraphics

// MARK: - FFmpegScanner

/// Scans video files for corruption using ffprobe (metadata) and ffmpeg (error detection).
///
/// Runs two phases:
/// 1. **Probe** -- ffprobe extracts codec, resolution, duration, etc.
/// 2. **Error scan** -- `ffmpeg -v error -i <file> -f null -` surfaces decode errors,
///    timestamp discontinuities, truncation, and other corruption signals.
///
/// The actor isolates mutable state (the running `Process` reference) and exposes a
/// single async entry point that reports progress via a `@Sendable` callback.
actor FFmpegScanner {

    // MARK: - Errors

    enum ScannerError: LocalizedError {
        case ffmpegNotFound
        case ffprobeNotFound
        case probeFailed(String)
        case scanFailed(String)
        case cancelled

        var errorDescription: String? {
            switch self {
            case .ffmpegNotFound:
                "ffmpeg binary not found. Bundle it in Resources or install via Homebrew."
            case .ffprobeNotFound:
                "ffprobe binary not found. Bundle it in Resources or install via Homebrew."
            case .probeFailed(let detail):
                "ffprobe failed: \(detail)"
            case .scanFailed(let detail):
                "ffmpeg scan failed: \(detail)"
            case .cancelled:
                "Scan was cancelled."
            }
        }
    }

    // MARK: - Properties

    private let toolResolver: BundledToolResolver
    /// Reference to the currently running process so it can be terminated on cancellation.
    /// Process is not Sendable, but access is serialised by the actor.
    private nonisolated(unsafe) var currentProcess: Process?

    // MARK: - Init

    init(toolResolver: BundledToolResolver = .shared) {
        self.toolResolver = toolResolver
    }

    // MARK: - Public API

    /// Scans a video file for corruption.
    ///
    /// - Parameters:
    ///   - file: The video file to scan.
    ///   - onProgress: Called with progress updates (throttled to ~10/sec).
    /// - Returns: A `ScanResult` describing the file health.
    func scan(
        file: VideoFile,
        progress onProgress: @Sendable @escaping (ScanProgress) -> Void
    ) async throws -> ScanResult {
        let startTime = Date()

        // Resolve tool paths up-front.
        guard let ffprobePath = toolResolver.path(for: .ffprobe) else {
            throw ScannerError.ffprobeNotFound
        }
        guard let ffmpegPath = toolResolver.path(for: .ffmpeg) else {
            throw ScannerError.ffmpegNotFound
        }

        // -- Phase 1: Probe metadata ------------------------------------------------

        onProgress(ScanProgress(
            currentFrame: 0,
            estimatedTotalFrames: nil,
            phase: .inspectingContainer,
            startTime: startTime
        ))

        let metadata: VideoMetadata
        do {
            metadata = try await probeMetadata(file: file, ffprobePath: ffprobePath)
        } catch {
            // ffprobe failed entirely — treat as not a valid media file.
            return ScanResult(
                fileID: file.id,
                status: .errors,
                issues: [ScanIssue(
                    type: .unsupportedCodec,
                    severity: .error,
                    description: "Not a valid media file"
                )],
                metadata: nil,
                duration: 0,
                engineUsed: .ffmpeg,
                isRemuxFixable: false
            )
        }

        // No video or audio codec detected — file has no recognizable media streams.
        if metadata.videoCodec == nil && metadata.audioCodec == nil {
            return ScanResult(
                fileID: file.id,
                status: .errors,
                issues: [ScanIssue(
                    type: .unsupportedCodec,
                    severity: .error,
                    description: "Not a valid media file"
                )],
                metadata: metadata,
                duration: 0,
                engineUsed: .ffmpeg,
                isRemuxFixable: false
            )
        }

        try Task.checkCancellation()

        // -- Phase 2: Error scan ----------------------------------------------------

        let estimatedTotalFrames = metadata.totalFrames

        onProgress(ScanProgress(
            currentFrame: 0,
            estimatedTotalFrames: estimatedTotalFrames,
            phase: .analyzingVideo,
            startTime: startTime
        ))

        let issues = try await runErrorScan(
            file: file,
            ffmpegPath: ffmpegPath,
            estimatedTotalFrames: estimatedTotalFrames,
            startTime: startTime,
            onProgress: onProgress
        )

        // -- Build result -----------------------------------------------------------

        onProgress(ScanProgress(
            currentFrame: estimatedTotalFrames ?? 0,
            estimatedTotalFrames: estimatedTotalFrames,
            phase: .complete,
            startTime: startTime
        ))

        let status = computeStatus(from: issues)
        let isRemuxFixable = computeIsRemuxFixable(from: issues)
        let elapsed = Date().timeIntervalSince(startTime)

        return ScanResult(
            fileID: file.id,
            status: status,
            issues: issues,
            metadata: metadata,
            duration: elapsed,
            engineUsed: .ffmpeg,
            isRemuxFixable: isRemuxFixable
        )
    }

    /// Cancels the currently running process, if any.
    func cancel() {
        if let process = currentProcess, process.isRunning {
            process.terminate()
        }
        currentProcess = nil
    }

    // MARK: - Phase 1: Probe Metadata

    private func probeMetadata(
        file: VideoFile,
        ffprobePath: URL
    ) async throws -> VideoMetadata {
        let arguments = [
            "-v", "quiet",
            "-print_format", "json",
            "-show_format",
            "-show_streams",
            file.url.path
        ]

        let result = try await runProcess(
            executableURL: ffprobePath,
            arguments: arguments
        )

        if result.exitCode != 0 {
            let stderr = String(data: result.stderr, encoding: .utf8) ?? ""
            throw ScannerError.probeFailed(stderr)
        }

        return parseProbeJSON(result.stdout)
    }

    private nonisolated func parseProbeJSON(_ data: Data) -> VideoMetadata {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return VideoMetadata(
                videoCodec: nil, audioCodec: nil, resolution: nil,
                duration: nil, bitrate: nil, frameRate: nil,
                totalFrames: nil, audioChannels: nil,
                audioSampleRate: nil, containerFormat: nil
            )
        }

        let streams = json["streams"] as? [[String: Any]] ?? []
        let format = json["format"] as? [String: Any] ?? [:]

        var videoCodec: String?
        var audioCodec: String?
        var resolution: CGSize?
        var frameRate: Double?
        var totalFrames: Int?
        var audioChannels: Int?
        var audioSampleRate: Double?

        for stream in streams {
            let codecType = stream["codec_type"] as? String ?? ""
            let codecName = stream["codec_name"] as? String

            switch codecType {
            case "video":
                if videoCodec == nil { videoCodec = codecName }

                if resolution == nil,
                   let w = stream["width"] as? Int,
                   let h = stream["height"] as? Int {
                    resolution = CGSize(width: w, height: h)
                }

                if frameRate == nil, let rStr = stream["r_frame_rate"] as? String {
                    frameRate = parseRationalFrameRate(rStr)
                }

                if totalFrames == nil {
                    // nb_frames is the most reliable when present.
                    if let nbStr = stream["nb_frames"] as? String, let nb = Int(nbStr) {
                        totalFrames = nb
                    }
                }

            case "audio":
                if audioCodec == nil { audioCodec = codecName }
                if audioChannels == nil, let ch = stream["channels"] as? Int {
                    audioChannels = ch
                }
                if audioSampleRate == nil,
                   let srStr = stream["sample_rate"] as? String,
                   let sr = Double(srStr) {
                    audioSampleRate = sr
                }

            default:
                break
            }
        }

        // Duration from format (seconds as string).
        let duration: TimeInterval?
        if let dStr = format["duration"] as? String, let d = Double(dStr) {
            duration = d
        } else {
            duration = nil
        }

        // Bitrate from format.
        let bitrate: Int64?
        if let bStr = format["bit_rate"] as? String, let b = Int64(bStr) {
            bitrate = b
        } else {
            bitrate = nil
        }

        // If nb_frames wasn't available, estimate from duration and frame rate.
        if totalFrames == nil, let dur = duration, let fps = frameRate, fps > 0 {
            totalFrames = Int(dur * fps)
        }

        let containerFormat = format["format_name"] as? String

        return VideoMetadata(
            videoCodec: videoCodec,
            audioCodec: audioCodec,
            resolution: resolution,
            duration: duration,
            bitrate: bitrate,
            frameRate: frameRate,
            totalFrames: totalFrames,
            audioChannels: audioChannels,
            audioSampleRate: audioSampleRate,
            containerFormat: containerFormat
        )
    }

    // MARK: - Phase 2: Error Scan

    private func runErrorScan(
        file: VideoFile,
        ffmpegPath: URL,
        estimatedTotalFrames: Int?,
        startTime: Date,
        onProgress: @Sendable @escaping (ScanProgress) -> Void
    ) async throws -> [ScanIssue] {
        let arguments = [
            "-nostdin",
            "-v", "error",
            "-i", file.url.path,
            "-f", "null",
            "-"
        ]

        // Collected issues and stderr lines (protected by NSLock for readabilityHandler).
        let collector = StderrCollector(
            estimatedTotalFrames: estimatedTotalFrames,
            startTime: startTime,
            onProgress: onProgress
        )

        try await runProcessWithRealtimeStderr(
            executableURL: ffmpegPath,
            arguments: arguments,
            collector: collector
        )

        return collector.issues
    }

    // MARK: - Stderr Collector

    /// Thread-safe collector for real-time stderr parsing during the ffmpeg error scan.
    ///
    /// `readabilityHandler` is called on an arbitrary dispatch queue, so all mutable state
    /// is protected by `NSLock`. The class is `@unchecked Sendable` because of that manual
    /// synchronisation.
    private final class StderrCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var _issues: [ScanIssue] = []
        private var _lastProgressUpdate = Date.distantPast
        private var _lastFrame: Int = 0
        private var _lineBuffer: String = ""

        private let estimatedTotalFrames: Int?
        private let startTime: Date
        private let onProgress: @Sendable (ScanProgress) -> Void

        /// Minimum interval between progress callbacks (~10 updates/sec).
        private let throttleInterval: TimeInterval = 0.1

        init(
            estimatedTotalFrames: Int?,
            startTime: Date,
            onProgress: @Sendable @escaping (ScanProgress) -> Void
        ) {
            self.estimatedTotalFrames = estimatedTotalFrames
            self.startTime = startTime
            self.onProgress = onProgress
        }

        var issues: [ScanIssue] {
            lock.lock()
            defer { lock.unlock() }
            return _issues
        }

        /// Called from `readabilityHandler` on an arbitrary queue.
        func processData(_ data: Data) {
            guard let chunk = String(data: data, encoding: .utf8), !chunk.isEmpty else { return }

            lock.lock()
            _lineBuffer.append(chunk)

            // Split on newlines; keep any trailing partial line in the buffer.
            var lines = _lineBuffer.components(separatedBy: "\n")
            if _lineBuffer.hasSuffix("\n") {
                _lineBuffer = ""
            } else {
                _lineBuffer = lines.removeLast()
            }
            lock.unlock()

            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }

                // Check for progress indicator (frame= lines from ffmpeg stats).
                if let frame = parseFrameCount(trimmed) {
                    lock.lock()
                    _lastFrame = frame
                    let shouldUpdate = shouldThrottle()
                    lock.unlock()

                    if shouldUpdate {
                        onProgress(ScanProgress(
                            currentFrame: frame,
                            estimatedTotalFrames: estimatedTotalFrames,
                            phase: .analyzingVideo,
                            startTime: startTime
                        ))
                    }
                    continue
                }

                // Parse as an issue line.
                let issue = classifyLine(trimmed)
                lock.lock()
                _issues.append(issue)
                lock.unlock()
            }
        }

        /// Flush any remaining partial line in the buffer.
        func flush() {
            lock.lock()
            let remaining = _lineBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            _lineBuffer = ""
            lock.unlock()

            guard !remaining.isEmpty else { return }
            let issue = classifyLine(remaining)
            lock.lock()
            _issues.append(issue)
            lock.unlock()
        }

        // MARK: Throttle

        private func shouldThrottle() -> Bool {
            // Must be called while lock is held.
            let now = Date()
            if now.timeIntervalSince(_lastProgressUpdate) >= throttleInterval {
                _lastProgressUpdate = now
                return true
            }
            return false
        }

        // MARK: Line Classification

        private func classifyLine(_ line: String) -> ScanIssue {
            let lower = line.lowercased()
            let timestamp = extractTimestamp(from: line)

            let issueType: IssueType
            let severity: IssueSeverity

            if lower.contains("truncat") {
                issueType = .truncation
                severity = .error
            } else if lower.contains("corrupt") {
                issueType = .corruptHeader
                severity = .error
            } else if lower.contains("error") {
                issueType = .decodeError
                severity = .error
            } else if lower.contains("non monotonous") || lower.contains("dts") || lower.contains("pts") {
                issueType = .syncError
                severity = .warning
            } else if lower.contains("invalid") || lower.contains("missing") {
                issueType = .containerStructure
                severity = .warning
            } else {
                issueType = .other
                severity = .warning
            }

            return ScanIssue(
                type: issueType,
                severity: severity,
                timestamp: timestamp,
                description: line
            )
        }

        // MARK: Parsing Helpers

        /// Extracts a timestamp (in seconds) from ffmpeg stderr lines.
        ///
        /// Matches patterns like `time=00:01:23.45` or raw PTS values `pts=12345` / `pts_time=1.234`.
        private func extractTimestamp(from line: String) -> Double? {
            // time=HH:MM:SS.ss
            if let range = line.range(of: #"time=(\d{2}):(\d{2}):(\d{2}(?:\.\d+)?)"#,
                                       options: .regularExpression) {
                let matched = String(line[range])
                let numbers = matched.dropFirst(5) // drop "time="
                let parts = numbers.split(separator: ":")
                if parts.count == 3,
                   let h = Double(parts[0]),
                   let m = Double(parts[1]),
                   let s = Double(parts[2]) {
                    return h * 3600 + m * 60 + s
                }
            }

            // pts_time=<seconds>
            if let range = line.range(of: #"pts_time=([\d.]+)"#, options: .regularExpression) {
                let matched = String(line[range])
                let value = matched.dropFirst(9) // drop "pts_time="
                return Double(value)
            }

            // pts=<integer>  (assume 90kHz timebase, common in MPEG-TS)
            if let range = line.range(of: #"pts=(\d+)"#, options: .regularExpression) {
                let matched = String(line[range])
                let value = matched.dropFirst(4) // drop "pts="
                if let pts = Double(value) {
                    return pts / 90_000.0
                }
            }

            return nil
        }

        /// Parses `frame=  123` or `frame=123` from an ffmpeg stats line.
        private func parseFrameCount(_ line: String) -> Int? {
            guard line.contains("frame=") else { return nil }
            if let range = line.range(of: #"frame=\s*(\d+)"#, options: .regularExpression) {
                let matched = String(line[range])
                let digits = matched
                    .replacingOccurrences(of: "frame=", with: "")
                    .trimmingCharacters(in: .whitespaces)
                return Int(digits)
            }
            return nil
        }
    }

    // MARK: - Process Execution

    /// Simple process execution that captures stdout and stderr.
    /// Used for ffprobe where we only need the final output.
    private func runProcess(
        executableURL: URL,
        arguments: [String]
    ) async throws -> (stdout: Data, stderr: Data, exitCode: Int32) {
        try Task.checkCancellation()

        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = executableURL
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            // Collect stdout/stderr data outside the termination handler to
            // avoid a race with pipe closure.
            let stdoutCollector = DataCollector()
            let stderrCollector = DataCollector()

            stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if !data.isEmpty {
                    stdoutCollector.append(data)
                }
            }

            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if !data.isEmpty {
                    stderrCollector.append(data)
                }
            }

            self.currentProcess = process

            process.terminationHandler = { [weak self] proc in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil

                // Read any remaining data after handlers are removed.
                stdoutCollector.append(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
                stderrCollector.append(stderrPipe.fileHandleForReading.readDataToEndOfFile())

                // Clear the process reference. The nonisolated(unsafe) access is safe
                // because only one termination handler fires per process, and the actor
                // doesn't access currentProcess concurrently with termination.
                self?.currentProcess = nil

                continuation.resume(returning: (
                    stdoutCollector.data,
                    stderrCollector.data,
                    proc.terminationStatus
                ))
            }

            do {
                try process.run()
            } catch {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                self.currentProcess = nil
                continuation.resume(throwing: error)
            }
        }
    }

    /// Runs a process with real-time stderr reading for progress reporting.
    /// Used for the ffmpeg error scan where we need to parse output as it streams.
    private func runProcessWithRealtimeStderr(
        executableURL: URL,
        arguments: [String],
        collector: StderrCollector
    ) async throws {
        try Task.checkCancellation()

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = executableURL
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            // Real-time stderr processing.
            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if !data.isEmpty {
                    collector.processData(data)
                }
            }

            self.currentProcess = process

            process.terminationHandler = { [weak self] proc in
                // Stop the readability handlers.
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil

                // Process any remaining data.
                let remainingData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                if !remainingData.isEmpty {
                    collector.processData(remainingData)
                }
                collector.flush()

                self?.currentProcess = nil

                if proc.terminationStatus == 0 {
                    continuation.resume()
                } else if proc.terminationReason == .uncaughtSignal {
                    // Process was killed (e.g. by our cancel()).
                    continuation.resume(throwing: ScannerError.cancelled)
                } else {
                    // Non-zero exit is expected when ffmpeg finds errors in the file.
                    // The issues are already collected; treat as success.
                    continuation.resume()
                }
            }

            do {
                try process.run()

                // Monitor Task cancellation in a detached task.
                Task.detached { [weak process] in
                    while let p = process, p.isRunning {
                        if Task.isCancelled {
                            p.terminate()
                            return
                        }
                        try? await Task.sleep(nanoseconds: 100_000_000) // 100ms
                    }
                }
            } catch {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                self.currentProcess = nil
                continuation.resume(throwing: error)
            }
        }
    }

    // MARK: - Data Collector

    /// Thread-safe accumulator for `Data` chunks received from pipe readability handlers.
    private final class DataCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var _parts: [Data] = []

        func append(_ data: Data) {
            guard !data.isEmpty else { return }
            lock.lock()
            _parts.append(data)
            lock.unlock()
        }

        var data: Data {
            lock.lock()
            defer { lock.unlock() }
            var combined = Data()
            for part in _parts {
                combined.append(part)
            }
            return combined
        }
    }

    // MARK: - Result Computation

    private nonisolated func computeStatus(from issues: [ScanIssue]) -> ScanStatus {
        if issues.contains(where: { $0.severity == .error }) {
            return .errors
        } else if issues.contains(where: { $0.severity == .warning }) {
            return .warnings
        } else {
            return .healthy
        }
    }

    /// Returns `true` if all issues are container-level and can be fixed by remuxing
    /// (i.e. no bitstream/decode/truncation errors that require transcoding).
    private nonisolated func computeIsRemuxFixable(from issues: [ScanIssue]) -> Bool {
        guard !issues.isEmpty else { return true }

        let transcodingRequired: Set<IssueType> = [
            .decodeError,
            .bitstreamError,
            .truncation
        ]

        return !issues.contains { transcodingRequired.contains($0.type) }
    }

    // MARK: - Utilities

    private nonisolated func parseRationalFrameRate(_ rational: String) -> Double? {
        let parts = rational.split(separator: "/")
        guard parts.count == 2,
              let num = Double(parts[0]),
              let den = Double(parts[1]),
              den != 0 else { return nil }
        return num / den
    }
}
