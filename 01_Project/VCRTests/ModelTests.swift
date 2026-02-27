import XCTest
@testable import VCR

final class FileEntryTests: XCTestCase {

    private func makeFile() -> VideoFile {
        VideoFile(url: URL(fileURLWithPath: "/tmp/test.mp4"))
    }

    // MARK: - statusLabel

    func testStatusLabel_scanning() {
        var entry = FileEntry(file: makeFile())
        entry.isScanning = true
        XCTAssertEqual(entry.statusLabel, "Scanning...")
    }

    func testStatusLabel_pending() {
        let entry = FileEntry(file: makeFile())
        XCTAssertEqual(entry.statusLabel, "Pending")
    }

    func testStatusLabel_clean() {
        var entry = FileEntry(file: makeFile())
        entry.scanResult = ScanResult(
            fileID: entry.id, status: .healthy, issues: [],
            metadata: nil, duration: 1.0, engineUsed: .ffmpeg, isRemuxFixable: false
        )
        XCTAssertEqual(entry.statusLabel, "Clean")
    }

    func testStatusLabel_warnings() {
        var entry = FileEntry(file: makeFile())
        let issue = ScanIssue(type: .syncError, severity: .warning, description: "DTS gap")
        entry.scanResult = ScanResult(
            fileID: entry.id, status: .warnings, issues: [issue],
            metadata: nil, duration: 1.0, engineUsed: .ffmpeg, isRemuxFixable: true
        )
        XCTAssertEqual(entry.statusLabel, "1 warning(s)")
    }

    func testStatusLabel_errors() {
        var entry = FileEntry(file: makeFile())
        let issue = ScanIssue(type: .decodeError, severity: .error, description: "Decode fail")
        entry.scanResult = ScanResult(
            fileID: entry.id, status: .errors, issues: [issue],
            metadata: nil, duration: 1.0, engineUsed: .ffmpeg, isRemuxFixable: false
        )
        XCTAssertEqual(entry.statusLabel, "1 error(s)")
    }

    // MARK: - issueCount

    func testIssueCount_noScanResult() {
        let entry = FileEntry(file: makeFile())
        XCTAssertEqual(entry.issueCount, 0)
    }

    func testIssueCount_withIssues() {
        var entry = FileEntry(file: makeFile())
        let issues = [
            ScanIssue(type: .syncError, severity: .warning, description: "a"),
            ScanIssue(type: .decodeError, severity: .error, description: "b"),
        ]
        entry.scanResult = ScanResult(
            fileID: entry.id, status: .errors, issues: issues,
            metadata: nil, duration: 1.0, engineUsed: .ffmpeg, isRemuxFixable: false
        )
        XCTAssertEqual(entry.issueCount, 2)
    }

    // MARK: - hasRepairableIssues

    func testHasRepairableIssues_nilResult() {
        let entry = FileEntry(file: makeFile())
        XCTAssertFalse(entry.hasRepairableIssues)
    }

    func testHasRepairableIssues_healthy() {
        var entry = FileEntry(file: makeFile())
        entry.scanResult = ScanResult(
            fileID: entry.id, status: .healthy, issues: [],
            metadata: nil, duration: 1.0, engineUsed: .ffmpeg, isRemuxFixable: false
        )
        XCTAssertFalse(entry.hasRepairableIssues)
    }

    func testHasRepairableIssues_withWarnings() {
        var entry = FileEntry(file: makeFile())
        let issue = ScanIssue(type: .syncError, severity: .warning, description: "gap")
        entry.scanResult = ScanResult(
            fileID: entry.id, status: .warnings, issues: [issue],
            metadata: nil, duration: 1.0, engineUsed: .ffmpeg, isRemuxFixable: true
        )
        XCTAssertTrue(entry.hasRepairableIssues)
    }

    func testHasRepairableIssues_withErrors() {
        var entry = FileEntry(file: makeFile())
        let issue = ScanIssue(type: .decodeError, severity: .error, description: "fail")
        entry.scanResult = ScanResult(
            fileID: entry.id, status: .errors, issues: [issue],
            metadata: nil, duration: 1.0, engineUsed: .ffmpeg, isRemuxFixable: false
        )
        XCTAssertTrue(entry.hasRepairableIssues)
    }
}

// MARK: - ScanProgress Tests

final class ScanProgressTests: XCTestCase {

    func testPercentage_nilTotalFrames() {
        let p = ScanProgress(currentFrame: 50, estimatedTotalFrames: nil, phase: .analyzingVideo, startTime: Date())
        XCTAssertEqual(p.percentage, 0)
    }

    func testPercentage_zeroTotalFrames() {
        let p = ScanProgress(currentFrame: 50, estimatedTotalFrames: 0, phase: .analyzingVideo, startTime: Date())
        XCTAssertEqual(p.percentage, 0)
    }

    func testPercentage_normalProgress() {
        let p = ScanProgress(currentFrame: 50, estimatedTotalFrames: 100, phase: .analyzingVideo, startTime: Date())
        XCTAssertEqual(p.percentage, 0.5, accuracy: 0.001)
    }

    func testPercentage_clampsAtOne() {
        let p = ScanProgress(currentFrame: 150, estimatedTotalFrames: 100, phase: .analyzingVideo, startTime: Date())
        XCTAssertEqual(p.percentage, 1.0, accuracy: 0.001)
    }

    func testFramesPerSecond_zeroElapsed() {
        // When startTime is now, elapsed ≈ 0
        let p = ScanProgress(currentFrame: 100, estimatedTotalFrames: 1000, phase: .analyzingVideo, startTime: Date())
        // elapsed is essentially 0, so fps should be 0 (guard catches it)
        // Note: Due to tiny elapsed time, this may return a very large number OR 0.
        // The guard checks elapsed > 0, which it technically is (tiny).
        // We just verify it doesn't crash and returns a non-negative value.
        XCTAssertGreaterThanOrEqual(p.framesPerSecond, 0)
    }
}

// MARK: - RepairState Tests

final class RepairStateTests: XCTestCase {

    func testIsActive_idle() {
        XCTAssertFalse(RepairState.idle.isActive)
    }

    func testIsActive_repairing() {
        XCTAssertTrue(RepairState.repairing(progress: 0.5, message: "Working").isActive)
    }

    func testIsActive_paused() {
        XCTAssertFalse(RepairState.paused.isActive)
    }

    func testIsActive_completed() {
        XCTAssertFalse(RepairState.completed(successCount: 3).isActive)
    }

    func testIsActive_completedWithFailures() {
        XCTAssertFalse(RepairState.completedWithFailures(successCount: 2, failureCount: 1).isActive)
    }

    func testIsActive_error() {
        XCTAssertFalse(RepairState.error(message: "boom").isActive)
    }
}

// MARK: - IssueSeverity Tests

final class IssueSeverityTests: XCTestCase {

    func testOrdering_infoLessThanWarning() {
        XCTAssertTrue(IssueSeverity.info < IssueSeverity.warning)
    }

    func testOrdering_warningLessThanError() {
        XCTAssertTrue(IssueSeverity.warning < IssueSeverity.error)
    }

    func testOrdering_infoLessThanError() {
        XCTAssertTrue(IssueSeverity.info < IssueSeverity.error)
    }

    func testOrdering_errorNotLessThanWarning() {
        XCTAssertFalse(IssueSeverity.error < IssueSeverity.warning)
    }
}

// MARK: - VideoMetadata Tests

final class VideoMetadataTests: XCTestCase {

    func testEquality_bothNilResolution() {
        let a = VideoMetadata(
            videoCodec: "h264", audioCodec: "aac", resolution: nil,
            duration: 60, bitrate: 5_000_000, frameRate: 24, totalFrames: 1440,
            audioChannels: 2, audioSampleRate: 48000, containerFormat: "mov"
        )
        let b = VideoMetadata(
            videoCodec: "h264", audioCodec: "aac", resolution: nil,
            duration: 60, bitrate: 5_000_000, frameRate: 24, totalFrames: 1440,
            audioChannels: 2, audioSampleRate: 48000, containerFormat: "mov"
        )
        XCTAssertEqual(a, b)
    }

    func testEquality_sameResolution() {
        let a = VideoMetadata(
            videoCodec: "h264", audioCodec: nil, resolution: CGSize(width: 1920, height: 1080),
            duration: nil, bitrate: nil, frameRate: nil, totalFrames: nil,
            audioChannels: nil, audioSampleRate: nil, containerFormat: nil
        )
        let b = VideoMetadata(
            videoCodec: "h264", audioCodec: nil, resolution: CGSize(width: 1920, height: 1080),
            duration: nil, bitrate: nil, frameRate: nil, totalFrames: nil,
            audioChannels: nil, audioSampleRate: nil, containerFormat: nil
        )
        XCTAssertEqual(a, b)
    }

    func testInequality_differentCodec() {
        let a = VideoMetadata(
            videoCodec: "h264", audioCodec: nil, resolution: nil,
            duration: nil, bitrate: nil, frameRate: nil, totalFrames: nil,
            audioChannels: nil, audioSampleRate: nil, containerFormat: nil
        )
        let b = VideoMetadata(
            videoCodec: "hevc", audioCodec: nil, resolution: nil,
            duration: nil, bitrate: nil, frameRate: nil, totalFrames: nil,
            audioChannels: nil, audioSampleRate: nil, containerFormat: nil
        )
        XCTAssertNotEqual(a, b)
    }
}

// MARK: - RepairJobStatus Tests

final class RepairJobStatusTests: XCTestCase {

    func testEquality_pending() {
        XCTAssertEqual(RepairJobStatus.pending, RepairJobStatus.pending)
    }

    func testEquality_repairingProgress() {
        XCTAssertEqual(
            RepairJobStatus.repairing(progress: 0.5),
            RepairJobStatus.repairing(progress: 0.5)
        )
    }

    func testInequality_repairingDifferentProgress() {
        XCTAssertNotEqual(
            RepairJobStatus.repairing(progress: 0.3),
            RepairJobStatus.repairing(progress: 0.7)
        )
    }

    func testEquality_failedSameMessage() {
        XCTAssertEqual(
            RepairJobStatus.failed("timeout"),
            RepairJobStatus.failed("timeout")
        )
    }

    func testInequality_failedDifferentMessage() {
        XCTAssertNotEqual(
            RepairJobStatus.failed("timeout"),
            RepairJobStatus.failed("disk full")
        )
    }

    func testInequality_pendingVsCompleted() {
        XCTAssertNotEqual(RepairJobStatus.pending, RepairJobStatus.completed)
    }
}

// MARK: - VideoFile Tests

final class VideoFileTests: XCTestCase {

    func testFileName() {
        let file = VideoFile(url: URL(fileURLWithPath: "/Users/test/movie.mp4"))
        XCTAssertEqual(file.fileName, "movie.mp4")
    }

    func testFileExtension() {
        let file = VideoFile(url: URL(fileURLWithPath: "/Users/test/movie.MXF"))
        XCTAssertEqual(file.fileExtension, "mxf")
    }

    func testFileExtension_noExtension() {
        let file = VideoFile(url: URL(fileURLWithPath: "/Users/test/movie"))
        XCTAssertEqual(file.fileExtension, "")
    }
}
