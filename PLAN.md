# Execution Plan

## Goal
Build VCR MVP — a macOS app that scans video files for corruption and repairs them via remux, reusing proven code from VideoAnalyzer, P2toMXF, and Penumbra.

## Decisions (locked for execution)
- **macOS 14+** (per spec, even though VideoAnalyzer targets 15+; adapt APIs as needed)
- **MXF deferred** to v2 (spec says out of scope for MVP)
- **ffmpeg bundled** (arm64 binary in Resources, like P2toMXF)
- **@Observable** (not ObservableObject) for ViewModels (Swift 6 / VideoAnalyzer pattern)
- **Actors** for services, **class with NSLock** for FFmpegRepairEngine (Process reference)

## Source Reuse Map
| Source | Files to Adapt | Target |
|--------|---------------|--------|
| VideoAnalyzer | MediaFile, AnalysisResult, MediaIssue, MediaMetadata, AnalysisProgress | VCR/Models/ |
| VideoAnalyzer | AVFoundationAnalyzer, FFmpegAnalyzer, AnalysisCoordinator | VCR/Services/ |
| VideoAnalyzer | ContainerInspector protocol, ISOBMFFInspector | VCR/Services/ContainerInspection/ |
| P2toMXF | BundledToolResolver, FFmpegWrapper (Process + stderr parsing) | VCR/Services/ |
| Penumbra | ExportManager queue loop, ExportState enum, retry logic | VCR/Services/RepairQueueManager |

## Tasks

### Wave 1: Project Scaffold + Foundation (parallel - no dependencies)

- [x] **Task 1.1**: Create `project.yml` (XcodeGen config) — based on VideoAnalyzer's, adapted for macOS 14+, bundled ffmpeg resource, ENABLE_APP_SANDBOX=NO, ENABLE_HARDENED_RUNTIME=YES -> `project.yml`
- [x] **Task 1.2**: Create app entry point — `VCRApp.swift` (SwiftUI @main), `VCR.entitlements` (disable-library-validation, allow-unsigned-executable-memory) -> `VCR/App/`
- [x] **Task 1.3**: Create all data models — `VideoFile`, `ScanResult`, `ScanIssue`, `ScanProgress`, `RepairJob`, `RepairState`, `VideoMetadata` (adapted from VideoAnalyzer models, made macOS 14+ compatible) -> `VCR/Models/`
- [x] **Task 1.4**: Create `BundledToolResolver` — adapted from P2toMXF (just .ffmpeg + .ffprobe cases, Bundle.main.url + Homebrew fallback) -> `VCR/Services/BundledToolResolver.swift`

### Wave 2: Scan Engine (depends on Wave 1)

- [x] **Task 2.1**: Create `AVFoundationScanner` actor — frame-by-frame decode analysis via AVAssetReader, timestamp gap detection, truncation detection (adapted from VideoAnalyzer's AVFoundationAnalyzer) -> `VCR/Services/AVFoundationScanner.swift`
- [x] **Task 2.2**: Create `FFmpegScanner` actor — runs `ffmpeg -v error -i file -f null -` via bundled binary, parses stderr for errors (adapted from VideoAnalyzer's FFmpegAnalyzer) -> `VCR/Services/FFmpegScanner.swift`
- [x] **Task 2.3**: Create `ScanCoordinator` actor — dual-engine routing (AVFoundation for MP4/MOV, ffmpeg for others), concurrency limit (default 2), progress aggregation (adapted from VideoAnalyzer's AnalysisCoordinator) -> `VCR/Services/ScanCoordinator.swift`
- [x] **Task 2.4**: Create ContainerInspection — `ContainerInspector` protocol + `ISOBMFFInspector` for MP4/MOV box validation, `isRemuxFixable` flag (adapted from VideoAnalyzer) -> `VCR/Services/ContainerInspection/`

### Wave 3: Repair Engine (depends on Wave 1 models)

- [x] **Task 3.1**: Create `FFmpegRepairEngine` — class with NSLock, runs remux via `ffmpeg -c copy`, real-time stderr parsing with OutputCollector (10/s throttle), cancellation via Process.terminate() (adapted from P2toMXF's FFmpegWrapper) -> `VCR/Services/FFmpegRepairEngine.swift`
- [x] **Task 3.2**: Create `RepairQueueManager` — @Observable @MainActor, iterative while-true queue loop, auto-retry (max 2), skip support, RepairState enum (idle/repairing/completed/error), IOPMAssertion sleep prevention (adapted from Penumbra's ExportManager) -> `VCR/Services/RepairQueueManager.swift`

### Wave 4: UI Layer (depends on Wave 2 + 3)

- [x] **Task 4.1**: Create `MainViewModel` + `ContentView` — @Observable @MainActor ViewModel owns ScanCoordinator + RepairQueueManager, drives all UI state; ContentView uses NavigationSplitView (sidebar + detail) -> `VCR/ViewModels/MainViewModel.swift`, `VCR/Views/ContentView.swift`
- [x] **Task 4.2**: Create `FileListView` + `DropZoneView` — sidebar file list with status icons, issue counts; drop zone accepts MP4/MOV files + folders (recursive), deduplication -> `VCR/Views/FileListView.swift`, `VCR/Views/DropZoneView.swift`
- [x] **Task 4.3**: Create `ScanDetailView` — file metadata display, issue list with type/severity/timestamp/frame/description, scan progress indicator -> `VCR/Views/ScanDetailView.swift`
- [x] **Task 4.4**: Create `RepairQueueView` — queue list with per-file progress, start/cancel controls, repair strategy display, output location info -> `VCR/Views/RepairQueueView.swift`
- [x] **Task 4.5**: Create `SettingsView` — output folder config (same folder + suffix vs custom), ffmpeg version display, auto-scan toggle -> `VCR/Views/SettingsView.swift`

### Wave 5: Integration + Verification

- [x] **Task 5.1**: XcodeGen project generation + clean build verification — run `xcodegen generate`, then `xcodebuild clean build`
- [x] **Task 5.2**: Edge case handling — 0-byte files, non-video files, permission errors, disk full detection, duplicate file dedup, output filename collision (auto-increment suffix)
- [x] **Task 5.3**: Update PROJECT_STATE.md — move to Build phase, update progress, record completion

## Notes
- Wave 2 and Wave 3 can run in parallel (both depend only on Wave 1 models)
- ffmpeg binary must be manually placed in `VCR/Resources/` before Wave 5 build — plan creates the resource reference but not the binary itself
- Each wave should produce compilable code (may have warnings but no errors)
