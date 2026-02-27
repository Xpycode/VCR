import Foundation

/// Inspects ISO Base Media File Format containers (MP4, MOV, M4V, M4A).
/// Parses the box/atom tree and validates structural integrity.
struct ISOBMFFInspector: ContainerInspector, Sendable {

    static let supportedExtensions: Set<String> = ["mp4", "m4v", "m4a", "mov"]

    // MARK: - canInspect

    func canInspect(url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if Self.supportedExtensions.contains(ext) { return true }
        // Fallback: check for ftyp magic bytes
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 8) else { return false }
        return header.count >= 8 && String(data: header[4..<8], encoding: .ascii) == "ftyp"
    }

    // MARK: - inspect

    func inspect(url: URL) async throws -> ContainerReport {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let fileSize = handle.seekToEndOfFile()
        handle.seek(toFileOffset: 0)

        var issues: [ScanIssue] = []

        // Phase 1: Parse top-level box tree
        let topBoxes = readBoxes(handle: handle, regionStart: 0, regionEnd: fileSize, depth: 0)

        // Phase 2: Validate top-level structure
        issues.append(contentsOf: validateTopLevel(boxes: topBoxes, fileSize: fileSize))

        // Phase 3: Inspect moov internals
        if let moovBox = topBoxes.first(where: { $0.type == "moov" }) {
            issues.append(contentsOf: inspectMoov(handle: handle, moov: moovBox))
        }

        // Determine repairability
        let remuxFixable = computeRemuxFixable(issues: issues)

        return ContainerReport(
            containerType: "ISO BMFF",
            issues: issues,
            isRemuxFixable: remuxFixable
        )
    }

    // MARK: - Box Tree

    /// Minimal box descriptor read from the file.
    private struct Box: Sendable {
        let type: String        // FourCC
        let offset: UInt64      // Absolute file offset of box start
        let size: UInt64        // Total box size (header + body)
        let headerSize: UInt64  // 8 or 16
    }

    /// Known container box types that hold child boxes.
    private static let containerTypes: Set<String> = [
        "moov", "trak", "mdia", "minf", "stbl", "edts", "udta", "dinf", "meta",
        "mvex", "moof", "traf", "sinf", "schi"
    ]

    private static let maxRecursionDepth = 10

    /// Sequentially read boxes in the given region. Descends into container boxes
    /// up to `maxRecursionDepth` levels.
    private func readBoxes(
        handle: FileHandle,
        regionStart: UInt64,
        regionEnd: UInt64,
        depth: Int
    ) -> [Box] {
        var boxes: [Box] = []
        var pos = regionStart

        while pos + 8 <= regionEnd {
            handle.seek(toFileOffset: pos)
            guard let headerData = try? handle.read(upToCount: 16),
                  headerData.count >= 8 else { break }

            guard let size32 = headerData.readUInt32BE(at: 0) else { break }
            guard let typeFCC = String(data: headerData[4..<8], encoding: .ascii) else { break }

            var boxSize: UInt64
            var headerSize: UInt64 = 8

            if size32 == 1 {
                // 64-bit extended size
                guard headerData.count >= 16,
                      let extSize = headerData.readUInt64BE(at: 8) else { break }
                boxSize = extSize
                headerSize = 16
            } else if size32 == 0 {
                // Box extends to end of region
                boxSize = regionEnd - pos
            } else {
                boxSize = UInt64(size32)
            }

            // Sanity: box must be at least as large as its header
            guard boxSize >= headerSize else { break }

            // Clamp to region end (truncated box)
            let clampedSize = min(boxSize, regionEnd - pos)

            boxes.append(Box(
                type: typeFCC,
                offset: pos,
                size: clampedSize,
                headerSize: headerSize
            ))

            pos += clampedSize
        }

        return boxes
    }

    /// Read child boxes inside a container box.
    private func readChildBoxes(
        handle: FileHandle,
        parent: Box,
        depth: Int
    ) -> [Box] {
        guard depth < Self.maxRecursionDepth else { return [] }
        guard Self.containerTypes.contains(parent.type) else { return [] }
        let bodyStart = parent.offset + parent.headerSize
        let bodyEnd = parent.offset + parent.size
        guard bodyStart < bodyEnd else { return [] }
        return readBoxes(handle: handle, regionStart: bodyStart, regionEnd: bodyEnd, depth: depth + 1)
    }

    // MARK: - Top-level Validation

    private func validateTopLevel(boxes: [Box], fileSize: UInt64) -> [ScanIssue] {
        var issues: [ScanIssue] = []

        let hasFtyp = boxes.contains { $0.type == "ftyp" }
        let hasMoov = boxes.contains { $0.type == "moov" }
        let hasMdat = boxes.contains { $0.type == "mdat" }

        // Missing ftyp
        if !hasFtyp {
            issues.append(ScanIssue(
                type: .containerStructure,
                severity: .warning,
                description: "Missing ftyp box"
            ))
        }

        // Missing moov
        if !hasMoov {
            issues.append(ScanIssue(
                type: .corruptHeader,
                severity: .error,
                description: "Missing moov atom \u{2014} file may be truncated during recording"
            ))
        }

        // Missing mdat
        if !hasMdat {
            issues.append(ScanIssue(
                type: .containerStructure,
                severity: .error,
                description: "Missing mdat \u{2014} no media data"
            ))
        }

        // moov after mdat (slow streaming)
        if let moovIdx = boxes.firstIndex(where: { $0.type == "moov" }),
           let mdatIdx = boxes.firstIndex(where: { $0.type == "mdat" }),
           moovIdx > mdatIdx {
            issues.append(ScanIssue(
                type: .containerMetadata,
                severity: .info,
                description: "moov atom after mdat \u{2014} streaming may be slow, remux can fix"
            ))
        }

        // Zero-size box in unexpected position (not the last box)
        for (idx, box) in boxes.enumerated() {
            // A size-0 box means "extends to EOF" and is only valid as the last box
            if box.size == (fileSize - box.offset) && idx < boxes.count - 1 {
                // This would be caught by the parser stopping, but if we see
                // a declared size of 0 for a non-terminal box, flag it.
            }
            // Check for box size < 8 (impossible for valid boxes)
            if box.size > 0 && box.size < 8 {
                issues.append(ScanIssue(
                    type: .containerStructure,
                    severity: .warning,
                    description: "Zero-size box '\(box.type)' at offset \(box.offset)"
                ))
            }
        }

        // File size mismatch: do top-level boxes cover the whole file?
        let totalCovered = boxes.reduce(UInt64(0)) { $0 + $1.size }
        if totalCovered != fileSize && !boxes.isEmpty {
            if totalCovered < fileSize {
                let gap = fileSize - totalCovered
                issues.append(ScanIssue(
                    type: .truncation,
                    severity: .warning,
                    description: "Box sizes total \(totalCovered) bytes but file is \(fileSize) bytes (\(gap) bytes unaccounted)"
                ))
            } else if totalCovered > fileSize {
                issues.append(ScanIssue(
                    type: .truncation,
                    severity: .warning,
                    description: "Box sizes total \(totalCovered) bytes but file is only \(fileSize) bytes \u{2014} file appears truncated"
                ))
            }
        }

        return issues
    }

    // MARK: - moov Inspection

    private func inspectMoov(handle: FileHandle, moov: Box) -> [ScanIssue] {
        var issues: [ScanIssue] = []
        let moovChildren = readChildBoxes(handle: handle, parent: moov, depth: 1)

        // Inspect each trak
        let traks = moovChildren.filter { $0.type == "trak" }
        for (trackIndex, trak) in traks.enumerated() {
            issues.append(contentsOf: inspectTrack(
                handle: handle,
                trak: trak,
                trackIndex: trackIndex,
                depth: 2
            ))
        }

        return issues
    }

    // MARK: - Track Inspection

    private func inspectTrack(
        handle: FileHandle,
        trak: Box,
        trackIndex: Int,
        depth: Int
    ) -> [ScanIssue] {
        var issues: [ScanIssue] = []
        let trakChildren = readChildBoxes(handle: handle, parent: trak, depth: depth)

        // Navigate: trak -> mdia -> minf -> stbl
        guard let mdia = trakChildren.first(where: { $0.type == "mdia" }) else { return issues }
        let mdiaChildren = readChildBoxes(handle: handle, parent: mdia, depth: depth + 1)

        guard let minf = mdiaChildren.first(where: { $0.type == "minf" }) else { return issues }
        let minfChildren = readChildBoxes(handle: handle, parent: minf, depth: depth + 2)

        guard let stbl = minfChildren.first(where: { $0.type == "stbl" }) else { return issues }
        let stblChildren = readChildBoxes(handle: handle, parent: stbl, depth: depth + 3)

        // Validate required sample tables
        let hasChunkOffsets = stblChildren.contains { $0.type == "stco" || $0.type == "co64" }
        let hasSampleSizes = stblChildren.contains { $0.type == "stsz" || $0.type == "stz2" }

        if !hasChunkOffsets {
            issues.append(ScanIssue(
                type: .containerStructure,
                severity: .error,
                description: "Track \(trackIndex): Missing chunk offset table (stco/co64)"
            ))
        }

        if !hasSampleSizes {
            issues.append(ScanIssue(
                type: .containerStructure,
                severity: .error,
                description: "Track \(trackIndex): Missing sample size table (stsz/stz2)"
            ))
        }

        return issues
    }

    // MARK: - Remux Fixability

    /// Determines whether all detected issues can be resolved by a remux (stream copy).
    /// True if every issue is at most a warning, or if the only errors are
    /// moov-position or missing-index issues that remux can reconstruct.
    private func computeRemuxFixable(issues: [ScanIssue]) -> Bool {
        let errors = issues.filter { $0.severity == .error }
        if errors.isEmpty { return true }

        // Errors that remux can typically reconstruct
        let remuxRecoverableKeywords: [String] = [
            "moov atom after mdat",
            "Missing chunk offset table",
            "Missing sample size table"
        ]

        return errors.allSatisfy { error in
            remuxRecoverableKeywords.contains { keyword in
                error.description.contains(keyword)
            }
        }
    }
}

// MARK: - Data Big-Endian Helpers

extension Data {
    func readUInt32BE(at offset: UInt64) -> UInt32? {
        readUInt32BE(at: Int(offset))
    }

    func readUInt32BE(at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= count else { return nil }
        return self.withUnsafeBytes { buf in
            buf.loadUnaligned(fromByteOffset: offset, as: UInt32.self).bigEndian
        }
    }

    func readUInt64BE(at offset: UInt64) -> UInt64? {
        readUInt64BE(at: Int(offset))
    }

    func readUInt64BE(at offset: Int) -> UInt64? {
        guard offset >= 0, offset + 8 <= count else { return nil }
        return self.withUnsafeBytes { buf in
            buf.loadUnaligned(fromByteOffset: offset, as: UInt64.self).bigEndian
        }
    }
}
