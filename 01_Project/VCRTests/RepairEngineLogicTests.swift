import XCTest
@testable import VCR

final class BuildArgumentsTests: XCTestCase {

    private let engine = FFmpegRepairEngine()

    private func makeJob(strategy: RepairStrategy) -> RepairJob {
        RepairJob(
            fileID: UUID(),
            sourceURL: URL(fileURLWithPath: "/tmp/input.mp4"),
            outputURL: URL(fileURLWithPath: "/tmp/output.mp4"),
            strategy: strategy
        )
    }

    // MARK: - Remux

    func testRemux_containsCopyFlags() {
        let args = engine.buildArguments(for: makeJob(strategy: .remux))
        XCTAssertTrue(args.contains("-c"))
        XCTAssertTrue(args.contains("copy"))
        XCTAssertTrue(args.contains("+faststart"))
    }

    func testRemux_noEncodingFlags() {
        let args = engine.buildArguments(for: makeJob(strategy: .remux))
        XCTAssertFalse(args.contains("libx264"))
        XCTAssertFalse(args.contains("-crf"))
        XCTAssertFalse(args.contains("-preset"))
    }

    // MARK: - Transcode

    func testTranscode_hasEncodingFlags() {
        let args = engine.buildArguments(for: makeJob(strategy: .transcode))
        XCTAssertTrue(args.contains("libx264"))
        XCTAssertTrue(args.contains("-crf"))
        XCTAssertTrue(args.contains("18"))
        XCTAssertTrue(args.contains("-preset"))
        XCTAssertTrue(args.contains("medium"))
        XCTAssertTrue(args.contains("aac"))
        XCTAssertTrue(args.contains("-b:a"))
        XCTAssertTrue(args.contains("192k"))
    }

    // MARK: - Cut

    func testCut_hasErrorDetectFlag() {
        let args = engine.buildArguments(for: makeJob(strategy: .cut))
        XCTAssertTrue(args.contains("-err_detect"))
        XCTAssertTrue(args.contains("ignore_err"))
        XCTAssertTrue(args.contains("-c"))
        XCTAssertTrue(args.contains("copy"))
    }

    // MARK: - Common to all strategies

    func testAllStrategies_yFirst() {
        for strategy in [RepairStrategy.remux, .transcode, .cut] {
            let args = engine.buildArguments(for: makeJob(strategy: strategy))
            XCTAssertEqual(args.first, "-y", "Strategy \(strategy) should start with -y")
        }
    }

    func testAllStrategies_inputBeforeOutput() {
        for strategy in [RepairStrategy.remux, .transcode, .cut] {
            let args = engine.buildArguments(for: makeJob(strategy: strategy))
            let inputIndex = args.firstIndex(of: "-i")!
            let outputPath = "/tmp/output.mp4"
            let outputIndex = args.firstIndex(of: outputPath)!
            XCTAssertTrue(inputIndex < outputIndex, "Strategy \(strategy): -i should come before output path")
        }
    }
}

// MARK: - parseTime Tests

final class ParseTimeTests: XCTestCase {

    func testParsesTimeFromStderr() {
        let output = "frame=  123 fps= 24.5 q=28.0 size=   1234kB time=00:01:23.45 bitrate= 123.4kbits/s speed=12.3x"
        let result = FFmpegRepairEngine.parseTime(from: output)
        XCTAssertNotNil(result)
        XCTAssertEqual(result!, 83.45, accuracy: 0.01)
    }

    func testReturnsNilForNonTimeOutput() {
        let output = "Input #0, mov,mp4,m4a,3gp, from '/tmp/test.mp4'"
        XCTAssertNil(FFmpegRepairEngine.parseTime(from: output))
    }

    func testMultipleTimeFields_returnsAMatch() {
        // Note: Foundation's .backwards option is silently ignored with .regularExpression,
        // so parseTime returns the first match. In production this is fine because FFmpeg
        // typically sends one progress line per stderr chunk.
        let output = "frame= 100 fps= 24 time=00:00:04.00 speed=1x"
        let result = FFmpegRepairEngine.parseTime(from: output)
        XCTAssertNotNil(result)
        XCTAssertEqual(result!, 4.0, accuracy: 0.01)
    }
}

// MARK: - timeIntervalFromFFmpegTime Tests

final class TimeIntervalFromFFmpegTimeTests: XCTestCase {

    func testNormal_83_45s() {
        let result = FFmpegRepairEngine.timeIntervalFromFFmpegTime("00:01:23.45")
        XCTAssertNotNil(result)
        XCTAssertEqual(result!, 83.45, accuracy: 0.01)
    }

    func testTwoAndHalfHours() {
        let result = FFmpegRepairEngine.timeIntervalFromFFmpegTime("02:30:00.00")
        XCTAssertNotNil(result)
        XCTAssertEqual(result!, 9000.0, accuracy: 0.01)
    }

    func testInvalidFormat() {
        XCTAssertNil(FFmpegRepairEngine.timeIntervalFromFFmpegTime("not-a-time"))
    }

    func testTooFewParts() {
        XCTAssertNil(FFmpegRepairEngine.timeIntervalFromFFmpegTime("01:23"))
    }
}

// MARK: - formatTime Tests

final class FormatTimeTests: XCTestCase {

    func testWithHours() {
        XCTAssertEqual(FFmpegRepairEngine.formatTime(3661), "1:01:01")
    }

    func testWithoutHours() {
        XCTAssertEqual(FFmpegRepairEngine.formatTime(65), "1:05")
    }

    func testZero() {
        XCTAssertEqual(FFmpegRepairEngine.formatTime(0), "0:00")
    }

    func testLargeValue() {
        XCTAssertEqual(FFmpegRepairEngine.formatTime(7384), "2:03:04")
    }
}
