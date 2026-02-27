# VCR (Video Corruption Repair)

macOS app that scans video files for corruption and repairs them via remux/transcode.

## Tech Stack
- **Language:** Swift 6, strict concurrency (`SWIFT_STRICT_CONCURRENCY: complete`)
- **UI:** SwiftUI + AppKit where SwiftUI falls short
- **macOS:** 14+ (Sonoma)
- **Build:** XcodeGen (`01_Project/project.yml`)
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
- `01_Project/` — Xcode project, source code, XcodeGen config
- `01_Project/VCR/` — Swift source (App, Models, Services, Views, ViewModels, Resources)
- `02_Design/` — Design files and icon exports
- `03_Screenshots/` — App Store / promotional screenshots
- `04_Exports/` — Built DMGs, apps (gitignored)
- `docs/` — Directions documentation

## Pointers
- Full spec: `docs/specs/vcr-mvp.md`
- Current state: `docs/PROJECT_STATE.md`
- Decisions: `docs/decisions.md`
- XcodeGen config: `01_Project/project.yml`
- FFmpeg bundling script: `01_Project/bundle-ffmpeg.sh`
