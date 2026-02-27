# Project State

> **Size limit: <100 lines.** This is a digest, not an archive. Details go in session logs.

## Identity
- **Project:** VCR (Video Corruption Repair)
- **One-liner:** macOS app that scans video files for corruption and repairs them via remux/transcode
- **Tags:** macOS, video, ffmpeg, repair, broadcast, media
- **Started:** 2026-02-25

## Current Position
- **Funnel:** build
- **Phase:** testing + polish
- **Focus:** 16/20 code review issues fixed → real-world testing needed
- **Status:** active
- **Last updated:** 2026-02-27

## Funnel Progress

| Funnel | Status | Gate |
|--------|--------|------|
| **Define** | done | Interview done, spec done, sibling audit done |
| **Plan** | done | PLAN.md created with 5 waves |
| **Build** | active | MVP + fix plan complete, testing remaining |

## Phase Progress
```
[##################..] 90% - All code complete, testing + polish remaining
```

| Phase | Status | Tasks |
|-------|--------|-------|
| Discovery | done | Interview complete |
| Planning | done | PLAN.md with 5 waves |
| Implementation | done | MVP waves 1-5 + fix plan waves 1-5 |
| Reliability | done | 16/20 issues fixed (4 deferred low-priority) |
| Polish | not started | Real-world testing, UI polish |

## Readiness

| Dimension | Status | Notes |
|-----------|--------|-------|
| Features | done | Core scan+repair, edge cases, all fixes applied |
| UI/Polish | WIP | AppKitToolbarButtonStyle applied, more conventions pending |
| Testing | WIP | 79 tests passing, regression tests TBD |
| Docs | WIP | Directions set up, PLAN.md tracks progress |
| Distribution | not started | FFmpeg bundled, needs signing + notarization |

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

**What was built:**
- MVP: 22 Swift files, dual-engine scan, repair queue, HSplitView + NSTableView UI
- Fix plan: 16/20 issues fixed — cancellation, state correctness, async safety, UI logic
- ProcessTracker + AppDelegate for clean quit
- VCRTests target scaffolded, 79 tests passing
- UI polish: AppKitToolbarButtonStyle + `.borderless`/`.toolbarRole(.editor)` fix for native toolbar buttons

**Deferred issues (low priority):**
- #17: AVFoundation frame timeout blocking cooperative thread (needs offload to dispatch queue)
- #18: `isUpdatingSelection` fragility (low risk in practice)
- #19: SplitView autosave timing (cosmetic)
- #20: Dynamic concurrency limit (user preference, not a bug)

**Next steps:**
- Continue UI polish (remaining conventions from plan)
- Write regression tests for fixed issues (settings, cancellation, repair status, isRemuxFixable)
- Real-world testing with corrupt video files (use VideoCorruptor)
- Manual smoke: cancel mid-scan, quit mid-repair, settings changes, second batch

---
*Updated by Claude. Source of truth for project position.*
