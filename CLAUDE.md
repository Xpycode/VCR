# VCR (Video Corruption Repair)

macOS app that scans video files for corruption and repairs them via remux/transcode.

## Tech Stack
- **Language:** Swift 6, strict concurrency (`SWIFT_STRICT_CONCURRENCY: complete`)
- **UI:** SwiftUI + AppKit where SwiftUI falls short
- **macOS:** 14+ (Sonoma)
- **Build:** XcodeGen (`project.yml`)
- **FFmpeg:** Bundled arm64 binary (via `Foundation.Process`)
- **Sandbox:** Disabled (Hardened Runtime for distribution)
- **Dependencies:** Apple frameworks only (no external SPM packages)

## Architecture
- **Pattern:** MVVM + actor-based services
- **Analysis:** Dual-engine — AVFoundation (MP4/MOV native) + ffmpeg (fallback/exotic formats)
- **Repair:** ffmpeg via `Foundation.Process` with real-time stderr progress parsing
- **Workflow:** Scan → Approve → Repair Queue

## Reference Projects
Code patterns borrowed from:
- **VideoAnalyzer** — analysis engine, MVVM structure
- **P2toMXF** — FFmpegWrapper, BundledToolResolver, process execution
- **Penumbra** — ExportManager queue, Metal playback (future)

## Key Directories
- `docs/` — Directions documentation
- `docs/specs/vcr-mvp.md` — MVP specification
- `docs/decisions.md` — Architecture decision log

## Pointers
- Full spec: `docs/specs/vcr-mvp.md`
- Current state: `docs/PROJECT_STATE.md`
