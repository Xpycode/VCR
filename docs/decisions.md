# Decisions Log

This file tracks the WHY behind technical and design decisions.

---

## 2026-02-25 — Bundle FFmpeg rather than require user install
**Context:** VideoAnalyzer requires user-installed ffmpeg. P2toMXF and Penumbra bundle it.
**Decision:** Bundle ffmpeg binary in app bundle.
**Rationale:** VCR targets broadcast professionals who need it to "just work." No CLI setup. P2toMXF proves the pattern (59MB bundled arm64 binary, BundledToolResolver for path resolution).
**Consequences:** Larger app size (~60MB for ffmpeg). Need code signing for bundled binary. Need entitlements (disable-library-validation, allow-unsigned-executable-memory).

## 2026-02-25 — XcodeGen for project generation
**Context:** VideoAnalyzer uses XcodeGen. P2toMXF and Penumbra use plain Xcode projects.
**Decision:** Use XcodeGen (project.yml).
**Rationale:** Cleaner git diffs, reproducible project files, easier to manage in AI-assisted development.
**Consequences:** Requires XcodeGen installed. One extra step to generate .xcodeproj.

## 2026-02-25 — Swift 6 with strict concurrency
**Context:** VideoAnalyzer uses Swift 6 + strict concurrency. Others use Swift 5.
**Decision:** Swift 6 with SWIFT_STRICT_CONCURRENCY: complete.
**Rationale:** Actor-based analysis/repair services benefit from compile-time concurrency checking. Catches threading bugs early.
**Consequences:** More upfront effort for Sendable conformance. Worth it for correctness.

## 2026-02-25 — macOS 14+ (Sonoma) deployment target
**Context:** Apps range from macOS 14 to 26. Investigated macOS 15 APIs.
**Decision:** macOS 14 (Sonoma).
**Rationale:** No compelling macOS 15-only APIs for video analysis/repair (AVFoundation additions are playback/streaming focused, subprocess improvements don't require 15, SwiftUI enhancements are macOS 26).
**Consequences:** Broader compatibility (~90% installed base). Can raise later if needed.

## 2026-02-25 — Repair-first product identity
**Context:** VideoAnalyzer focuses on analysis. VCR could overlap.
**Decision:** VCR is a repair tool. Analysis serves repair — it's the diagnostic step, not the product.
**Rationale:** User's goal is fixed files, not reports. The scan-approve-repair queue workflow reflects this.
**Consequences:** UI prioritizes repair actions over detailed analysis. VideoAnalyzer remains the deep-analysis tool.

## 2026-02-25 — Scan → Approve → Repair Queue workflow
**Context:** Could do immediate repair, linear scan-then-repair, or queue-based.
**Decision:** Queue-based: scan results → user approves → repair queue processes.
**Rationale:** Gives user control over what gets repaired and how. Supports batch workflows. Reference: Penumbra's ExportManager queue pattern.
**Consequences:** More UI states to manage (scan list, results, queue, processing). Worth it for user control.

---
*Add decisions as they are made. Future-you will thank present-you.*
