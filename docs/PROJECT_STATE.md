# Project State

> **Size limit: <100 lines.** This is a digest, not an archive. Details go in session logs.

## Identity
- **Project:** VCR (Video Corruption Repair)
- **One-liner:** macOS app that scans video files for corruption and repairs them via remux/transcode
- **Tags:** macOS, video, ffmpeg, repair, broadcast, media
- **Started:** 2026-02-25

## Current Position
- **Funnel:** build
- **Phase:** implementation
- **Focus:** MVP implementation complete, testing needed
- **Status:** active
- **Last updated:** 2026-02-27

## Funnel Progress

| Funnel | Status | Gate |
|--------|--------|------|
| **Define** | done | Interview done, spec done, sibling audit done |
| **Plan** | done | PLAN.md created with 5 waves |
| **Build** | active | Waves 1-5 complete, 16 tasks done |

## Phase Progress
```
[#################...] 85% - All waves implemented, testing + polish remaining
```

| Phase | Status | Tasks |
|-------|--------|-------|
| Discovery | done | Interview complete |
| Planning | done | PLAN.md with 5 waves |
| Implementation | done | Waves 1-5 complete |
| Polish | not started | Real-world testing, UI polish |

## Readiness

| Dimension | Status | Notes |
|-----------|--------|-------|
| Features | WIP | Core scan+repair implemented, edge cases added |
| UI/Polish | WIP | All views built, needs real-world testing |
| Testing | not started | No test passes yet |
| Docs | WIP | Directions set up, PLAN.md tracks progress |
| Distribution | not started | Needs ffmpeg bundling, signing |

## Tech Stack
- **Language:** Swift 6, strict concurrency
- **UI:** SwiftUI + AppKit where needed
- **macOS:** 14+ (Sonoma)
- **Build:** XcodeGen
- **FFmpeg:** Bundled binary
- **Sandbox:** Disabled (Hardened Runtime for distribution)

## Reference Projects
- **VideoAnalyzer** -- analysis engine reference (`/Users/sim/XcodeProjects/1-macOS/VideoAnalyzer`)
- **P2toMXF** -- remux + bundled ffmpeg reference (`/Users/sim/XcodeProjects/1-macOS/P2toMXF`)
- **Penumbra** -- export queue + playback reference (`/Users/sim/XcodeProjects/1-macOS/Penumbra`)

## Active Decisions
- 2026-02-25: XcodeGen for build system (newer tooling, used in VideoAnalyzer)
- 2026-02-25: Bundle ffmpeg (like P2toMXF/Penumbra, no user install required)
- 2026-02-25: macOS 14+ floor (broad compatibility, no compelling 15-only APIs identified)
- 2026-02-25: Repair-first app (analysis is a means to repair, not the end product)

## Blockers

None.

## Resume

**What was built (Waves 1-5):**
- Wave 1: Project scaffold, models, BundledToolResolver
- Wave 2: Scan engine (AVFoundation + FFmpeg + ScanCoordinator + ContainerInspection)
- Wave 3: Repair engine (FFmpegRepairEngine + RepairQueueManager)
- Wave 4: UI layer (MainViewModel + all views)
- Wave 5: Edge cases + verification

**Next steps:**
- Bundle ffmpeg binary into the app
- Real-world testing with corrupt files
- UI polish and edge case handling

---
*Updated by Claude. Source of truth for project position.*
