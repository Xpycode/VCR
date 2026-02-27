# Execution Plan: Unified Fix Plan (20 issues)

## Goal
Fix 20 issues identified across 3 code reviews — 6 waves, prioritized by dependency.

## Source
`docs/plans/unified-fix-plan--2026-02-27.md`

## Tasks

### Wave 1: Foundations (parallel - no dependencies)
- [x] **1a**: Add test target to XcodeGen config + test scaffolding → `project.yml`, `VCRTests/`
- [x] **1b**: Add `Equatable` conformance to FileEntry, ScanResult, RepairJob, ScanProgress, VideoMetadata → model files
- [x] **1c**: Replace manual field-by-field diff in FileTableView with `oldEntry != newEntry` → `FileTableView.swift`

### Wave 2: State Correctness (depends on Wave 1)
- [x] **2a**: Read `@AppStorage` keys from `UserDefaults` in MainViewModel init; observe changes → `MainViewModel.swift`
- [x] **2b**: Replace `FileEntry.repairJob: RepairJob?` with `repairJobID: UUID?`; derive live status → `FileEntry.swift`, `MainViewModel.swift`, `ScanDetailView.swift`
- [x] **2c**: Fix catch-block early return — always run cleanup → `MainViewModel.swift`
- [x] **2d**: `startProcessing()` skip completed jobs → `RepairQueueManager.swift`
- [x] **2e**: Fix `computeIsRemuxFixable` — already correct in AVFoundationScanner (no change needed)
- [x] **2f**: Fix `computeIsRemuxFixable` — return `false` for zero issues → `FFmpegScanner.swift`

### Wave 3: Cancellation & Process Lifecycle (depends on Wave 2)
- [x] **3a**: Replace `Task.detached` polling with `withTaskCancellationHandler` → `FFmpegScanner.swift`
- [x] **3b**: Make waiter queue cancellation-aware → `ScanCoordinator.swift`
- [x] **3c**: Move `currentProcess` assignment before `terminationHandler` → `FFmpegRepairEngine.swift`
- [x] **3d**: Remove direct status write from `cancelAll()` → `RepairQueueManager.swift`
- [x] **3e**: Create ProcessTracker + AppDelegate for quit cleanup → `ProcessTracker.swift`, `VCRApp.swift`

### Wave 4: Async Correctness (depends on Wave 3)
- [x] **4a**: Replace `waitUntilExit()` with continuation + terminationHandler → `BundledToolResolver.swift`
- [x] **4b**: Refactor `scanFiles` to worker-pool pattern → `ScanCoordinator.swift`

### Wave 5: UI Logic Fixes (depends on Wave 2)
- [x] **5a**: Fix context-menu repair to derive strategy from `isRemuxFixable` → `ContentView.swift`
- [x] **5b**: Make `outputURL(for:)` reservation-aware → `MainViewModel.swift`
- [x] **5c**: Only auto-reset `.completed`; leave `.completedWithFailures` stable → `RepairQueueManager.swift`

### Wave 6: Build Verification (depends on all)
- [x] **6a**: XcodeGen regenerate + clean build pass — 0 errors, 0 warnings
- [x] **6b**: Update PROJECT_STATE.md + session log
