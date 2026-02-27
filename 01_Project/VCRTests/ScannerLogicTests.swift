import XCTest
@testable import VCR

final class ComputeStatusTests: XCTestCase {

    private let scanner = FFmpegScanner()

    func testEmptyIssues_healthy() {
        let status = scanner.computeStatus(from: [])
        XCTAssertEqual(status, .healthy)
    }

    func testWarningsOnly_warnings() {
        let issues = [
            ScanIssue(type: .syncError, severity: .warning, description: "DTS gap"),
            ScanIssue(type: .containerStructure, severity: .warning, description: "Missing index"),
        ]
        XCTAssertEqual(scanner.computeStatus(from: issues), .warnings)
    }

    func testAnyError_dominates() {
        let issues = [
            ScanIssue(type: .syncError, severity: .warning, description: "DTS gap"),
            ScanIssue(type: .decodeError, severity: .error, description: "Decode fail"),
        ]
        XCTAssertEqual(scanner.computeStatus(from: issues), .errors)
    }

    func testInfoOnly_healthy() {
        let issues = [
            ScanIssue(type: .other, severity: .info, description: "Minor note"),
        ]
        XCTAssertEqual(scanner.computeStatus(from: issues), .healthy)
    }

    func testAllErrors_errors() {
        let issues = [
            ScanIssue(type: .decodeError, severity: .error, description: "a"),
            ScanIssue(type: .truncation, severity: .error, description: "b"),
        ]
        XCTAssertEqual(scanner.computeStatus(from: issues), .errors)
    }
}

// MARK: - computeIsRemuxFixable Tests

final class ComputeIsRemuxFixableTests: XCTestCase {

    private let scanner = FFmpegScanner()

    func testEmptyIssues_returnsFalse() {
        // CRITICAL: This was the bug — empty issues should NOT be remux-fixable
        XCTAssertFalse(scanner.computeIsRemuxFixable(from: []))
    }

    func testContainerIssuesOnly_returnsTrue() {
        let issues = [
            ScanIssue(type: .syncError, severity: .warning, description: "DTS gap"),
            ScanIssue(type: .containerStructure, severity: .warning, description: "Bad index"),
        ]
        XCTAssertTrue(scanner.computeIsRemuxFixable(from: issues))
    }

    func testCorruptHeader_returnsTrue() {
        let issues = [
            ScanIssue(type: .corruptHeader, severity: .error, description: "Corrupt moov"),
        ]
        XCTAssertTrue(scanner.computeIsRemuxFixable(from: issues))
    }

    func testDecodeError_returnsFalse() {
        let issues = [
            ScanIssue(type: .decodeError, severity: .error, description: "Frame corrupt"),
        ]
        XCTAssertFalse(scanner.computeIsRemuxFixable(from: issues))
    }

    func testBitstreamError_returnsFalse() {
        let issues = [
            ScanIssue(type: .bitstreamError, severity: .error, description: "Bitstream bad"),
        ]
        XCTAssertFalse(scanner.computeIsRemuxFixable(from: issues))
    }

    func testTruncation_returnsFalse() {
        let issues = [
            ScanIssue(type: .truncation, severity: .error, description: "Truncated"),
        ]
        XCTAssertFalse(scanner.computeIsRemuxFixable(from: issues))
    }

    func testMixedContainerAndDecode_returnsFalse() {
        // One bad issue poisons the whole set
        let issues = [
            ScanIssue(type: .syncError, severity: .warning, description: "DTS"),
            ScanIssue(type: .decodeError, severity: .error, description: "Decode fail"),
        ]
        XCTAssertFalse(scanner.computeIsRemuxFixable(from: issues))
    }

    func testContainerMetadata_returnsTrue() {
        let issues = [
            ScanIssue(type: .containerMetadata, severity: .warning, description: "Bad metadata"),
        ]
        XCTAssertTrue(scanner.computeIsRemuxFixable(from: issues))
    }
}

// MARK: - parseRationalFrameRate Tests

final class ParseRationalFrameRateTests: XCTestCase {

    private let scanner = FFmpegScanner()

    func testNormal_24fps() {
        let result = scanner.parseRationalFrameRate("24/1")
        XCTAssertNotNil(result)
        XCTAssertEqual(result!, 24.0, accuracy: 0.001)
    }

    func testNTSC_29_97fps() {
        let result = scanner.parseRationalFrameRate("30000/1001")
        XCTAssertNotNil(result)
        XCTAssertEqual(result!, 29.97, accuracy: 0.01)
    }

    func testZeroDenominator_nil() {
        XCTAssertNil(scanner.parseRationalFrameRate("24/0"))
    }

    func testZeroZero_nil() {
        XCTAssertNil(scanner.parseRationalFrameRate("0/0"))
    }

    func testSingleNumber_nil() {
        XCTAssertNil(scanner.parseRationalFrameRate("24"))
    }

    func testEmptyString_nil() {
        XCTAssertNil(scanner.parseRationalFrameRate(""))
    }
}

// MARK: - parseProbeJSON Tests

final class ParseProbeJSONTests: XCTestCase {

    private let scanner = FFmpegScanner()

    func testValidCompleteJSON() {
        let json: [String: Any] = [
            "streams": [
                [
                    "codec_type": "video",
                    "codec_name": "h264",
                    "width": 1920,
                    "height": 1080,
                    "r_frame_rate": "24/1",
                    "nb_frames": "1440",
                ],
                [
                    "codec_type": "audio",
                    "codec_name": "aac",
                    "channels": 2,
                    "sample_rate": "48000",
                ],
            ],
            "format": [
                "duration": "60.0",
                "bit_rate": "5000000",
                "format_name": "mov,mp4,m4a,3gp,3g2,mj2",
            ],
        ]
        let data = try! JSONSerialization.data(withJSONObject: json)
        let metadata = scanner.parseProbeJSON(data)

        XCTAssertEqual(metadata.videoCodec, "h264")
        XCTAssertEqual(metadata.audioCodec, "aac")
        XCTAssertEqual(metadata.resolution?.width, 1920)
        XCTAssertEqual(metadata.resolution?.height, 1080)
        XCTAssertEqual(metadata.frameRate!, 24.0, accuracy: 0.001)
        XCTAssertEqual(metadata.totalFrames, 1440)
        XCTAssertEqual(metadata.duration!, 60.0, accuracy: 0.001)
        XCTAssertEqual(metadata.bitrate, 5_000_000)
        XCTAssertEqual(metadata.audioChannels, 2)
        XCTAssertEqual(metadata.audioSampleRate!, 48000, accuracy: 0.1)
        XCTAssertEqual(metadata.containerFormat, "mov,mp4,m4a,3gp,3g2,mj2")
    }

    func testInvalidData_allNil() {
        let data = Data("not json".utf8)
        let metadata = scanner.parseProbeJSON(data)

        XCTAssertNil(metadata.videoCodec)
        XCTAssertNil(metadata.audioCodec)
        XCTAssertNil(metadata.resolution)
        XCTAssertNil(metadata.duration)
        XCTAssertNil(metadata.bitrate)
        XCTAssertNil(metadata.frameRate)
        XCTAssertNil(metadata.totalFrames)
    }

    func testEmptyData_allNil() {
        let metadata = scanner.parseProbeJSON(Data())

        XCTAssertNil(metadata.videoCodec)
        XCTAssertNil(metadata.audioCodec)
        XCTAssertNil(metadata.resolution)
    }

    func testNoNbFrames_estimatesFromDurationAndFPS() {
        let json: [String: Any] = [
            "streams": [
                [
                    "codec_type": "video",
                    "codec_name": "h264",
                    "width": 1920,
                    "height": 1080,
                    "r_frame_rate": "25/1",
                    // No nb_frames
                ],
            ],
            "format": [
                "duration": "10.0",
            ],
        ]
        let data = try! JSONSerialization.data(withJSONObject: json)
        let metadata = scanner.parseProbeJSON(data)

        // 10 seconds × 25 fps = 250 frames
        XCTAssertEqual(metadata.totalFrames, 250)
    }

    func testAudioOnlyStream() {
        let json: [String: Any] = [
            "streams": [
                [
                    "codec_type": "audio",
                    "codec_name": "aac",
                    "channels": 6,
                    "sample_rate": "48000",
                ],
            ],
            "format": [
                "duration": "120.0",
                "format_name": "wav",
            ],
        ]
        let data = try! JSONSerialization.data(withJSONObject: json)
        let metadata = scanner.parseProbeJSON(data)

        XCTAssertNil(metadata.videoCodec)
        XCTAssertEqual(metadata.audioCodec, "aac")
        XCTAssertEqual(metadata.audioChannels, 6)
        XCTAssertNil(metadata.resolution)
        XCTAssertNil(metadata.frameRate)
    }
}
