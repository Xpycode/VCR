# VCR MVP Specification

**Status:** Draft
**Created:** 2026-02-25
**Last Updated:** 2026-02-25

---

## Problem Statement

### What problem does this solve?
Video files — especially MP4s in broadcast environments — get corrupted during recording, transfer, or storage. Identifying what's wrong and fixing it currently requires CLI knowledge (ffmpeg, ffprobe), manual inspection of error logs, and guesswork about the right repair approach.

### Who has this problem?
Broadcast engineers, editors, and post-production staff dealing with corrupted media files. Also general users with broken video files.

### How do they solve it today?
- Run `ffmpeg -v error -i file.mp4 -f null -` manually and read stderr
- Try remuxing with `ffmpeg -c copy` and hope for the best
- Re-encode the entire file (slow, lossy)
- Discard the file entirely

---

## Proposed Solution

### One-Liner
A macOS app that scans video files for corruption, shows exactly what's wrong, and repairs them through intelligent remuxing — with options to transcode or cut broken sections.

### Key Capabilities
1. **Scan** — Analyze video files frame-by-frame for errors (decode failures, timestamp gaps, truncation, bad headers)
2. **Report** — Show clear results: what's wrong, where, and how severe
3. **Repair Queue** — User reviews scan results, approves repair strategy, queues files
4. **Remux** — Re-wrap container without re-encoding (fast, lossless for stream-level issues)
5. **Transcode** (v2) — Re-encode broken sections using original codec settings
6. **Cut** (v2) — Remove broken sections entirely, with TC handling options

### User Flow
1. User drops video file(s) onto VCR (or uses Open dialog)
2. VCR scans each file, showing progress and results in real-time
3. User reviews scan results — sees error list with timestamps, severity, type
4. User approves repair: chooses strategy (remux / transcode section / cut section)
5. Approved files move to repair queue
6. VCR processes queue, showing progress
7. Repaired files are output (same folder + suffix, or user-chosen folder)

---

## Acceptance Criteria

### Core: File Import
- [ ] Given the app is open, when user drops MP4/MOV files onto the window, then files are added to the scan list
- [ ] Given the app is open, when user drops a folder, then all MP4/MOV files within (recursive) are added
- [ ] Given the app is open, when user clicks Open, then a file picker allows selecting MP4/MOV files

### Core: Scanning
- [ ] Given files are added, when scan starts, then each file is analyzed frame-by-frame
- [ ] Given a scan is running, when progress updates, then the UI shows per-file progress (% and frame count)
- [ ] Given a file has decode errors, when scan completes, then errors are listed with timestamp and frame number
- [ ] Given a file has timestamp gaps, when scan completes, then gaps are listed with location and duration
- [ ] Given a file is truncated, when scan completes, then the truncation point is identified
- [ ] Given a file is clean, when scan completes, then it shows "No issues found"
- [ ] Given a scan is running, when user cancels, then scan stops gracefully

### Core: Results Display
- [ ] Given scan is complete, when user selects a file, then detail view shows: status (clean/warnings/errors), issue list, file metadata
- [ ] Given issues exist, when viewing detail, then each issue shows: type, severity (error/warning/info), timestamp, frame number, description
- [ ] Given the file list, when viewing it, then files show: name, format, duration, size, status icon, issue count

### Core: Repair Queue
- [ ] Given a scanned file has issues, when user approves repair, then file moves to the repair queue
- [ ] Given files are in the queue, when user starts repair, then files are processed sequentially
- [ ] Given repair is running, when progress updates, then the UI shows per-file progress
- [ ] Given repair is running, when user cancels, then current repair stops and remaining queue is preserved

### Core: Remux Repair
- [ ] Given a file is queued for remux, when repair runs, then ffmpeg remuxes with `-c copy` (no re-encoding)
- [ ] Given remux completes, when output is written, then file is saved to the configured output location
- [ ] Given default settings, when output is written, then filename is `original_repaired.ext` in the same folder
- [ ] Given user chose output folder, when output is written, then file goes to that folder
- [ ] Given remux fails, when error occurs, then user sees the error and file stays in queue for retry

### Core: Settings
- [ ] Given settings view, when user configures output, then they can choose: same folder + suffix, or custom output folder
- [ ] Given settings view, when user views ffmpeg info, then bundled ffmpeg version is displayed

### Edge Cases
- [ ] Given a 0-byte file, when scanning, then show "Empty file" error (no crash)
- [ ] Given a non-video file (e.g., .txt renamed to .mp4), then show "Not a valid media file"
- [ ] Given a file >10GB, when scanning, then memory usage stays stable (streaming analysis, not loading into RAM)
- [ ] Given output filename already exists, when saving, then auto-increment suffix (`_repaired_1`, `_repaired_2`)
- [ ] Given the same file is dropped twice, when processing, then it's deduplicated

### Error States
- [ ] Given ffmpeg bundle is missing/corrupt, when app launches, then show clear error with guidance
- [ ] Given disk is full, when writing output, then show error before corrupting output
- [ ] Given source file is deleted during repair, then show error and skip to next queue item
- [ ] Given file permissions deny read access, when scanning, then show permissions error

---

## Technical Considerations

### Architecture
- **Pattern:** MVVM + Services (like VideoAnalyzer)
- **Analysis engine:** Dual-engine — AVFoundation (MP4/MOV) + ffmpeg (fallback/MXF)
- **Repair engine:** ffmpeg via Foundation.Process
- **Concurrency:** Actor-based services, async/await, configurable scan parallelism

### Dependencies
- Swift 6.0, macOS 14+
- FFmpeg + FFprobe (bundled arm64 binaries)
- XcodeGen for project generation
- No external SPM packages (Apple frameworks only)

### Key Reference Code
- **Scanning:** VideoAnalyzer's `AVFoundationAnalyzer` + `FFmpegAnalyzer` + `AnalysisCoordinator`
- **FFmpeg process execution:** P2toMXF's `FFmpegWrapper` (Process + real-time stderr parsing)
- **Bundled binary resolution:** P2toMXF's `BundledToolResolver`
- **Export/repair queue:** Penumbra's `ExportManager` (queue state machine, retry logic)

### Performance
- Streaming frame-by-frame analysis (not loading full file into memory)
- Configurable concurrency limit for parallel scans (default: 2)
- Progress throttling (max 10 updates/second to UI)

### Security
- Non-sandboxed (required for subprocess execution)
- Hardened Runtime enabled (required for notarization)
- Entitlements: `disable-library-validation`, `allow-unsigned-executable-memory`
- No network access required

---

## Out of Scope (MVP)

- **Transcode repair** — re-encoding broken sections (v2)
- **Cut repair** — removing broken sections with TC handling (v2)
- **Video preview/playback** — seeing the video with error markers (v2, reference Penumbra)
- **MXF format support** — MP4/MOV first, MXF later
- **Report export** — saving scan results to CSV/JSON (nice-to-have)
- **Batch persistence** — saving/restoring file lists between sessions
- **Subtitle/metadata preservation** during remux (verify but defer)

---

## Open Questions

| Question | Status | Answer |
|----------|--------|--------|
| Should remux use ffmpeg only, or AVFoundation for export too? | Resolved | Use whichever engine suits the container/codec best — AVFoundation for native formats (MP4/MOV), ffmpeg for everything else |
| What ffmpeg build to bundle? (static vs dynamic, which codecs?) | Resolved | Dynamic build (arm64), bundled with required dylibs |
| Should scan auto-start on drop, or wait for user to click Scan? | Resolved | Auto-scan on drop. Add a toggle in settings to disable auto-scan if user prefers manual |
| How to handle files with issues that remux can't fix? | Open | TBD — needs design. For MVP: flag as "remux may not fully repair" with issue details. Transcode/cut options come in v2 |

---

## Related

- Decisions: `docs/decisions.md`
- Reference: VideoAnalyzer, P2toMXF, Penumbra codebases
- Session: `docs/sessions/2026-02-25.md`
