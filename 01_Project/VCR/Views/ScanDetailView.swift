import SwiftUI

struct ScanDetailView: View {
    let entry: FileEntry
    var viewModel: MainViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // 1. File Header
                fileHeader

                // 2. Scan Progress (if scanning)
                if entry.isScanning, let progress = entry.scanProgress {
                    scanProgressSection(progress)
                }

                // 3. Scan Results (if complete)
                if let result = entry.scanResult {
                    resultSummary(result)

                    if let metadata = result.metadata {
                        metadataSection(metadata)
                    }

                    if !result.issues.isEmpty {
                        issuesSection(result.issues)
                    }

                    repairSection(result)
                }

                // 4. Repair Job Status (if queued)
                if let job = viewModel.repairJob(for: entry) {
                    repairJobSection(job)
                }
            }
            .padding()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - File Header

    private var fileHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.file.fileName)
                .font(.title)
                .fontWeight(.bold)
                .lineLimit(2)
                .textSelection(.enabled)

            Text(entry.file.url.deletingLastPathComponent().path(percentEncoded: false))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)

            HStack(spacing: 12) {
                Label(formatFileSize(entry.file.fileSize), systemImage: "doc")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if let date = entry.file.modificationDate {
                    Label(date.formatted(date: .abbreviated, time: .shortened), systemImage: "clock")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Scan Progress

    private func scanProgressSection(_ progress: ScanProgress) -> some View {
        GroupBox("Scanning") {
            VStack(alignment: .leading, spacing: 10) {
                ProgressView(value: progress.percentage) {
                    Text(phaseLabel(progress.phase))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .progressViewStyle(.linear)

                if progress.percentage > 0 {
                    Text("\(Int(progress.percentage * 100))%")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 16) {
                    if let total = progress.estimatedTotalFrames {
                        Text("Frame \(progress.currentFrame) / \(total)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Frame \(progress.currentFrame)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if progress.framesPerSecond > 0 {
                        Text("\(Int(progress.framesPerSecond)) frames/sec")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Button("Cancel Scan") {
                    viewModel.cancelScan(id: entry.id)
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Result Summary

    private func resultSummary(_ result: ScanResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                statusBadge(result.status, issueCount: result.issues.count)
                engineBadge(result.engineUsed)
            }

            HStack(spacing: 16) {
                Text("Scanned in \(String(format: "%.1f", result.duration))s")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if result.status != .healthy {
                    if result.isRemuxFixable {
                        Label("Remux can fix all issues", systemImage: "checkmark.seal")
                            .font(.subheadline)
                            .foregroundStyle(.green)
                    } else {
                        Label("Some issues may need transcode", systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    // MARK: - Metadata Section

    private func metadataSection(_ metadata: VideoMetadata) -> some View {
        GroupBox("File Info") {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                if let container = metadata.containerFormat {
                    GridRow {
                        metadataLabel("Container")
                        metadataValue(container)
                    }
                }
                if let videoCodec = metadata.videoCodec {
                    GridRow {
                        metadataLabel("Video Codec")
                        metadataValue(videoCodec)
                    }
                }
                if let audioCodec = metadata.audioCodec {
                    GridRow {
                        metadataLabel("Audio Codec")
                        metadataValue(audioCodec)
                    }
                }
                if let resolution = metadata.resolution {
                    GridRow {
                        metadataLabel("Resolution")
                        metadataValue("\(Int(resolution.width))x\(Int(resolution.height))")
                    }
                }
                if let fps = metadata.frameRate {
                    GridRow {
                        metadataLabel("Frame Rate")
                        metadataValue(String(format: "%.2f fps", fps))
                    }
                }
                if let duration = metadata.duration {
                    GridRow {
                        metadataLabel("Duration")
                        metadataValue(formatDuration(duration))
                    }
                }
                if let bitrate = metadata.bitrate {
                    GridRow {
                        metadataLabel("Bitrate")
                        metadataValue(formatBitrate(bitrate))
                    }
                }
                if let totalFrames = metadata.totalFrames {
                    GridRow {
                        metadataLabel("Total Frames")
                        metadataValue("\(totalFrames)")
                    }
                }
                if let channels = metadata.audioChannels {
                    GridRow {
                        metadataLabel("Audio")
                        if let rate = metadata.audioSampleRate {
                            metadataValue("\(channels)ch \(String(format: "%.1f", rate / 1000.0))kHz")
                        } else {
                            metadataValue("\(channels)ch")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func metadataLabel(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .gridColumnAlignment(.trailing)
    }

    private func metadataValue(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.monospaced())
            .textSelection(.enabled)
            .gridColumnAlignment(.leading)
    }

    // MARK: - Issues Section

    private func issuesSection(_ issues: [ScanIssue]) -> some View {
        GroupBox("Issues (\(issues.count))") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(issues) { issue in
                    issueRow(issue)

                    if issue.id != issues.last?.id {
                        Divider()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func issueRow(_ issue: ScanIssue) -> some View {
        HStack(alignment: .top, spacing: 8) {
            severityIcon(issue.severity)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(issueTypeLabel(issue.type))
                        .font(.subheadline)
                        .fontWeight(.medium)

                    if let ts = issue.timestamp {
                        Text(formatTimestamp(ts))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
                    }

                    if let frame = issue.frameNumber {
                        Text("Frame \(frame)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
                    }
                }

                Text(issue.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }

    // MARK: - Repair Section

    private func repairSection(_ result: ScanResult) -> some View {
        Group {
            if entry.hasRepairableIssues && entry.repairJobID == nil {
                VStack(alignment: .leading, spacing: 8) {
                    let recommended = result.isRemuxFixable ? RepairStrategy.remux : .transcode
                    Text("Recommended: \(strategyLabel(recommended))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    Button {
                        viewModel.queueRepair(for: entry.id, strategy: recommended)
                    } label: {
                        Label("Queue Repair", systemImage: "wrench.and.screwdriver")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    // MARK: - Repair Job Section

    private func repairJobSection(_ job: RepairJob) -> some View {
        GroupBox("Repair") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    repairStatusIcon(job.status)
                    Text(repairStatusLabel(job.status))
                        .font(.subheadline)
                        .fontWeight(.medium)
                }

                if case .repairing(let progress) = job.status {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                    Text("\(Int(progress * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if case .failed(let message) = job.status {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }

                Label {
                    Text(job.outputURL.lastPathComponent)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } icon: {
                    Image(systemName: "arrow.right.doc")
                        .foregroundStyle(.secondary)
                }

                Text("Strategy: \(strategyLabel(job.strategy))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Badge / Icon Helpers

    private func statusBadge(_ status: ScanStatus, issueCount: Int) -> some View {
        let config: (String, Color) = switch status {
        case .healthy:  ("Clean", .green)
        case .warnings: ("Warnings (\(issueCount))", .yellow)
        case .errors:   ("Errors (\(issueCount))", .red)
        }

        return Text(config.0)
            .font(.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(config.1, in: Capsule())
    }

    private func engineBadge(_ engine: ScanEngine) -> some View {
        let label = switch engine {
        case .avFoundation: "AVFoundation"
        case .ffmpeg:       "FFmpeg"
        }

        return Text(label)
            .font(.caption)
            .fontWeight(.medium)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
    }

    private func severityIcon(_ severity: IssueSeverity) -> some View {
        switch severity {
        case .info:
            return Image(systemName: "info.circle.fill")
                .foregroundStyle(.blue)
        case .warning:
            return Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
        case .error:
            return Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private func repairStatusIcon(_ status: RepairJobStatus) -> some View {
        switch status {
        case .pending:
            Image(systemName: "clock")
                .foregroundStyle(.secondary)
        case .preparing:
            Image(systemName: "gear")
                .foregroundStyle(.blue)
        case .repairing:
            Image(systemName: "arrow.triangle.2.circlepath")
                .foregroundStyle(.blue)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
        case .cancelled:
            Image(systemName: "slash.circle")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Label Helpers

    private func phaseLabel(_ phase: ScanPhase) -> String {
        switch phase {
        case .loading:             "Loading file..."
        case .inspectingContainer: "Inspecting container..."
        case .analyzingVideo:      "Analyzing video..."
        case .analyzingAudio:      "Analyzing audio..."
        case .complete:            "Complete"
        }
    }

    private func repairStatusLabel(_ status: RepairJobStatus) -> String {
        switch status {
        case .pending:              "Pending"
        case .preparing:            "Preparing..."
        case .repairing(let p):     "Repairing (\(Int(p * 100))%)..."
        case .completed:            "Completed"
        case .failed:               "Failed"
        case .cancelled:            "Cancelled"
        }
    }

    private func strategyLabel(_ strategy: RepairStrategy) -> String {
        switch strategy {
        case .remux:     "Remux (fast, lossless)"
        case .transcode: "Transcode (slower, re-encodes)"
        case .cut:       "Cut (trim damaged sections)"
        }
    }

    private func issueTypeLabel(_ type: IssueType) -> String {
        switch type {
        case .decodeError:        "Decode Error"
        case .timestampGap:       "Timestamp Gap"
        case .truncation:         "Truncation"
        case .missingTrack:       "Missing Track"
        case .corruptHeader:      "Corrupt Header"
        case .unsupportedCodec:   "Unsupported Codec"
        case .containerStructure: "Container Structure"
        case .containerMetadata:  "Container Metadata"
        case .bitstreamError:     "Bitstream Error"
        case .syncError:          "Sync Error"
        case .other:              "Other"
        }
    }

    // MARK: - Formatting Helpers

    /// Format file size using ByteCountFormatter.
    private func formatFileSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Format a duration as "M:SS" or "H:MM:SS".
    private func formatDuration(_ seconds: TimeInterval) -> String {
        let totalSeconds = Int(seconds)
        let h = totalSeconds / 3600
        let m = (totalSeconds % 3600) / 60
        let s = totalSeconds % 60

        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        } else {
            return String(format: "%d:%02d", m, s)
        }
    }

    /// Format a timestamp as "HH:MM:SS.ss".
    private func formatTimestamp(_ seconds: Double) -> String {
        let totalSeconds = Int(seconds)
        let h = totalSeconds / 3600
        let m = (totalSeconds % 3600) / 60
        let s = totalSeconds % 60
        let frac = Int((seconds - Double(totalSeconds)) * 100)
        return String(format: "%02d:%02d:%02d.%02d", h, m, s, frac)
    }

    /// Format bitrate as "X.X Mbps" or "X kbps".
    private func formatBitrate(_ bps: Int64) -> String {
        if bps >= 1_000_000 {
            return String(format: "%.1f Mbps", Double(bps) / 1_000_000.0)
        } else {
            return String(format: "%d kbps", bps / 1000)
        }
    }
}
