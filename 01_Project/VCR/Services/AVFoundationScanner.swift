import AVFoundation
import CoreMedia

// MARK: - AVFoundationScanner

/// Scans video files for corruption using AVFoundation's AVAssetReader.
/// Walks every video frame and audio buffer to detect decode errors,
/// timestamp gaps, and truncation.
actor AVFoundationScanner {

    // MARK: - Public API

    /// Scan a video file for corruption, reporting progress along the way.
    /// - Parameters:
    ///   - file: The video file to scan.
    ///   - progressHandler: Callback invoked on progress updates.
    /// - Returns: A `ScanResult` describing all detected issues.
    func scan(
        file: VideoFile,
        progressHandler: @Sendable (ScanProgress) -> Void
    ) async throws -> ScanResult {
        let startTime = Date()

        progressHandler(ScanProgress(
            currentFrame: 0,
            estimatedTotalFrames: nil,
            phase: .loading,
            startTime: startTime
        ))

        let asset = AVURLAsset(url: file.url)

        // Verify the file is readable
        let isReadable = try await asset.load(.isReadable)
        guard isReadable else {
            return buildResult(
                fileID: file.id,
                issues: [ScanIssue(
                    type: .other,
                    severity: .error,
                    description: "File is not readable by AVFoundation"
                )],
                metadata: nil,
                startTime: startTime
            )
        }

        // Extract metadata
        let metadata: VideoMetadata
        do {
            metadata = try await extractMetadata(from: asset, fileURL: file.url)
        } catch {
            return buildResult(
                fileID: file.id,
                issues: [ScanIssue(
                    type: .other,
                    severity: .error,
                    description: "Failed to load asset metadata: \(error.localizedDescription)"
                )],
                metadata: nil,
                startTime: startTime
            )
        }

        var allIssues: [ScanIssue] = []

        // Inspect container
        progressHandler(ScanProgress(
            currentFrame: 0,
            estimatedTotalFrames: metadata.totalFrames,
            phase: .inspectingContainer,
            startTime: startTime
        ))

        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)

        if videoTracks.isEmpty && audioTracks.isEmpty {
            allIssues.append(ScanIssue(
                type: .missingTrack,
                severity: .error,
                description: "No video or audio tracks found in file"
            ))
        }

        // Analyze video tracks
        for track in videoTracks {
            let issues = try await analyzeVideoTrack(
                track,
                asset: asset,
                metadata: metadata,
                progressHandler: progressHandler,
                startTime: startTime
            )
            allIssues.append(contentsOf: issues)
        }

        // Analyze audio tracks
        for track in audioTracks {
            let issues = try await analyzeAudioTrack(
                track,
                asset: asset,
                progressHandler: progressHandler,
                startTime: startTime
            )
            allIssues.append(contentsOf: issues)
        }

        // Final progress
        progressHandler(ScanProgress(
            currentFrame: metadata.totalFrames ?? 0,
            estimatedTotalFrames: metadata.totalFrames,
            phase: .complete,
            startTime: startTime
        ))

        return buildResult(
            fileID: file.id,
            issues: allIssues,
            metadata: metadata,
            startTime: startTime
        )
    }

    // MARK: - Metadata Extraction

    private func extractMetadata(from asset: AVAsset, fileURL: URL) async throws -> VideoMetadata {
        let tracks = try await asset.load(.tracks)
        let duration = try await asset.load(.duration)
        let durationSeconds = CMTimeGetSeconds(duration)

        var videoCodec: String?
        var audioCodec: String?
        var resolution: CGSize?
        var frameRate: Double?
        var audioChannels: Int?
        var audioSampleRate: Double?
        var containerFormat: String?
        var bitrate: Int64?

        // Estimate bitrate from file size and duration
        // (AVAsset does not expose a direct bitrate property for all formats)
        if durationSeconds > 0 {
            var totalEstimatedRate: Float = 0
            for track in tracks {
                let rate = try await track.load(.estimatedDataRate)
                totalEstimatedRate += rate
            }
            if totalEstimatedRate > 0 {
                bitrate = Int64(totalEstimatedRate)
            }
        }

        for track in tracks {
            let mediaType = track.mediaType
            let formatDescriptions = try await track.load(.formatDescriptions)

            switch mediaType {
            case .video:
                let naturalSize = try await track.load(.naturalSize)
                let nominalFrameRate = try await track.load(.nominalFrameRate)
                resolution = naturalSize
                frameRate = Double(nominalFrameRate)

                if let desc = formatDescriptions.first {
                    let fourCC = CMFormatDescriptionGetMediaSubType(desc)
                    videoCodec = fourCCString(fourCC)
                }

            case .audio:
                if let desc = formatDescriptions.first {
                    let fourCC = CMFormatDescriptionGetMediaSubType(desc)
                    audioCodec = fourCCString(fourCC)

                    if let audioDesc = CMAudioFormatDescriptionGetStreamBasicDescription(desc) {
                        audioChannels = Int(audioDesc.pointee.mChannelsPerFrame)
                        audioSampleRate = audioDesc.pointee.mSampleRate
                    }
                }

            default:
                break
            }
        }

        // Derive container format from file extension
        let ext = fileURL.pathExtension.lowercased()
        switch ext {
        case "mp4", "m4v":
            containerFormat = "MPEG-4"
        case "mov":
            containerFormat = "QuickTime"
        case "mxf":
            containerFormat = "MXF"
        case "avi":
            containerFormat = "AVI"
        case "mkv":
            containerFormat = "Matroska"
        case "ts", "mts", "m2ts":
            containerFormat = "MPEG-TS"
        default:
            containerFormat = ext.isEmpty ? nil : ext.uppercased()
        }

        let totalFrames: Int?
        if let fr = frameRate, fr > 0, durationSeconds > 0 {
            totalFrames = Int(durationSeconds * fr)
        } else {
            totalFrames = nil
        }

        return VideoMetadata(
            videoCodec: videoCodec,
            audioCodec: audioCodec,
            resolution: resolution,
            duration: durationSeconds > 0 ? durationSeconds : nil,
            bitrate: bitrate,
            frameRate: frameRate,
            totalFrames: totalFrames,
            audioChannels: audioChannels,
            audioSampleRate: audioSampleRate,
            containerFormat: containerFormat
        )
    }

    // MARK: - Video Track Analysis

    private func analyzeVideoTrack(
        _ track: AVAssetTrack,
        asset: AVAsset,
        metadata: VideoMetadata,
        progressHandler: @Sendable (ScanProgress) -> Void,
        startTime: Date
    ) async throws -> [ScanIssue] {
        var issues: [ScanIssue] = []

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            return [ScanIssue(
                type: .decodeError,
                severity: .error,
                description: "Failed to create AVAssetReader: \(error.localizedDescription)"
            )]
        }

        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_422YpCbCr8
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        output.supportsRandomAccess = false

        guard reader.canAdd(output) else {
            return [ScanIssue(
                type: .decodeError,
                severity: .error,
                description: "Cannot add track output to AVAssetReader"
            )]
        }
        reader.add(output)

        guard reader.startReading() else {
            let desc = reader.error?.localizedDescription ?? "Unknown error"
            return [ScanIssue(
                type: .decodeError,
                severity: .error,
                description: "AVAssetReader failed to start: \(desc)"
            )]
        }

        let frameRate = metadata.frameRate ?? 30.0
        let expectedFrameDuration = 1.0 / frameRate
        let totalFrames = metadata.totalFrames

        var frameCount = 0
        var lastPTS = CMTime.invalid
        let frameTimeoutThreshold: TimeInterval = 10.0
        var frameStartTime = Date()

        progressHandler(ScanProgress(
            currentFrame: 0,
            estimatedTotalFrames: totalFrames,
            phase: .analyzingVideo,
            startTime: startTime
        ))

        while let sampleBuffer = output.copyNextSampleBuffer() {
            // Cancellation check
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }

            // Per-frame timeout detection
            let elapsed = Date().timeIntervalSince(frameStartTime)
            if elapsed > frameTimeoutThreshold {
                reader.cancelReading()
                issues.append(ScanIssue(
                    type: .decodeError,
                    severity: .error,
                    timestamp: lastPTS.isValid ? CMTimeGetSeconds(lastPTS) : nil,
                    frameNumber: frameCount,
                    description: "Frame decode timed out after \(Int(elapsed)) seconds at frame \(frameCount)"
                ))
                return issues
            }

            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

            // Timestamp gap detection
            if lastPTS.isValid && pts.isValid {
                let gap = CMTimeGetSeconds(pts) - CMTimeGetSeconds(lastPTS)
                if gap > expectedFrameDuration * 1.5 {
                    issues.append(ScanIssue(
                        type: .timestampGap,
                        severity: .warning,
                        timestamp: CMTimeGetSeconds(lastPTS),
                        frameNumber: frameCount,
                        description: String(
                            format: "Timestamp gap of %.3fs detected at frame %d (expected %.3fs)",
                            gap, frameCount, expectedFrameDuration
                        )
                    ))
                }
            }

            lastPTS = pts
            frameCount += 1
            frameStartTime = Date()

            // Report progress and yield every 100 frames
            if frameCount % 100 == 0 {
                progressHandler(ScanProgress(
                    currentFrame: frameCount,
                    estimatedTotalFrames: totalFrames,
                    phase: .analyzingVideo,
                    startTime: startTime
                ))
                await Task.yield()
            }
        }

        // Evaluate reader final status
        switch reader.status {
        case .failed:
            let desc = reader.error?.localizedDescription ?? "Unknown decode error"
            let errorCode = (reader.error as? NSError)?.code
            let lastTimestamp = lastPTS.isValid ? CMTimeGetSeconds(lastPTS) : nil

            var detail = "Decode failed after \(frameCount) frame\(frameCount == 1 ? "" : "s")"
            if let total = totalFrames, total > 0 {
                let pct = Int(Double(frameCount) / Double(total) * 100)
                detail += " (\(pct)% of file)"
            }
            if let ts = lastTimestamp, !ts.isNaN {
                let h = Int(ts) / 3600
                let m = (Int(ts) % 3600) / 60
                let s = Int(ts) % 60
                detail += " at \(String(format: "%02d:%02d:%02d", h, m, s))"
            }
            detail += ". \(desc)"
            if let code = errorCode {
                detail += " (error \(code))"
            }

            issues.append(ScanIssue(
                type: .decodeError,
                severity: .error,
                timestamp: lastTimestamp,
                frameNumber: frameCount,
                description: detail
            ))

        case .completed:
            // Truncation detection: fewer than 95% of expected frames
            if let total = totalFrames, total > 0 {
                let ratio = Double(frameCount) / Double(total)
                if ratio < 0.95 {
                    issues.append(ScanIssue(
                        type: .truncation,
                        severity: .warning,
                        frameNumber: frameCount,
                        description: "File may be truncated: decoded \(frameCount) of ~\(total) expected frames (\(Int(ratio * 100))%)"
                    ))
                }
            }

        default:
            break
        }

        return issues
    }

    // MARK: - Audio Track Analysis

    private func analyzeAudioTrack(
        _ track: AVAssetTrack,
        asset: AVAsset,
        progressHandler: @Sendable (ScanProgress) -> Void,
        startTime: Date
    ) async throws -> [ScanIssue] {
        var issues: [ScanIssue] = []

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            return [ScanIssue(
                type: .decodeError,
                severity: .error,
                description: "Failed to create AVAssetReader for audio: \(error.localizedDescription)"
            )]
        }

        // No output settings -- drain raw buffers to detect decode failures
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)

        guard reader.canAdd(output) else {
            return [ScanIssue(
                type: .decodeError,
                severity: .error,
                description: "Cannot add audio track output to AVAssetReader"
            )]
        }
        reader.add(output)

        guard reader.startReading() else {
            let desc = reader.error?.localizedDescription ?? "Unknown error"
            return [ScanIssue(
                type: .decodeError,
                severity: .error,
                description: "AVAssetReader failed to start for audio: \(desc)"
            )]
        }

        progressHandler(ScanProgress(
            currentFrame: 0,
            estimatedTotalFrames: nil,
            phase: .analyzingAudio,
            startTime: startTime
        ))

        var sampleCount = 0
        while let _ = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            sampleCount += 1

            // Yield every 1000 buffers to avoid starving the cooperative thread pool
            if sampleCount % 1000 == 0 {
                await Task.yield()
            }
        }

        if reader.status == .failed {
            let desc = reader.error?.localizedDescription ?? "Unknown audio decode error"
            issues.append(ScanIssue(
                type: .decodeError,
                severity: .error,
                description: "Audio track decode failed after \(sampleCount) buffers: \(desc)"
            ))
        }

        return issues
    }

    // MARK: - Result Builder

    private func buildResult(
        fileID: UUID,
        issues: [ScanIssue],
        metadata: VideoMetadata?,
        startTime: Date
    ) -> ScanResult {
        let status: ScanStatus
        if issues.contains(where: { $0.severity == .error }) {
            status = .errors
        } else if issues.contains(where: { $0.severity == .warning }) {
            status = .warnings
        } else {
            status = .healthy
        }

        let isRemuxFixable = computeIsRemuxFixable(issues: issues)

        return ScanResult(
            fileID: fileID,
            status: status,
            issues: issues,
            metadata: metadata,
            duration: Date().timeIntervalSince(startTime),
            engineUsed: .avFoundation,
            isRemuxFixable: isRemuxFixable
        )
    }

    /// Determines whether all detected issues can be fixed by a simple
    /// container remux (no transcode needed). Only container-level issue
    /// types qualify; any decode-level or bitstream-level error requires
    /// a full transcode.
    private func computeIsRemuxFixable(issues: [ScanIssue]) -> Bool {
        // No issues means nothing to fix
        guard !issues.isEmpty else { return false }

        let remuxableTypes: Set<IssueType> = [
            .timestampGap,
            .containerStructure,
            .containerMetadata
        ]

        // Every issue must be a remuxable type
        return issues.allSatisfy { remuxableTypes.contains($0.type) }
    }

    // MARK: - Helpers

    private func fourCCString(_ fourCC: FourCharCode) -> String {
        let bytes: [UInt8] = [
            UInt8((fourCC >> 24) & 0xFF),
            UInt8((fourCC >> 16) & 0xFF),
            UInt8((fourCC >> 8) & 0xFF),
            UInt8(fourCC & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii)?
            .trimmingCharacters(in: .whitespaces) ?? "unknown"
    }
}
