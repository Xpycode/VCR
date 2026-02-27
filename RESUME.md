# Resume: VCR Reliability Fixes

**Last session:** 2026-02-27
**Status:** Plan ready, implementation not started

## What happened
- Cross-referenced 2 prior code reviews + 2 prior implementation plans
- Ran 3 fresh agent reviews (services, models/viewmodel, views/UI)
- Found 5 new issues the prior reviews missed
- Created unified fix plan: `docs/plans/unified-fix-plan--2026-02-27.md`

## What to do next
Execute the unified fix plan, 6 waves:

1. **Wave 1** — Foundations: test target + `Equatable` on models + simplify FileTableView diffing
2. **Wave 2** — State correctness: wire settings, fix repair status drift, fix scan cleanup, fix isRemuxFixable semantics
3. **Wave 3** — Cancellation & process lifecycle: FFmpeg cancellation, ScanCoordinator waiters, ProcessTracker + AppDelegate
4. **Wave 4** — Async correctness: BundledToolResolver async, worker-pool for scan coordinator
5. **Wave 5** — UI logic: context-menu repair strategy, outputURL reservation, auto-reset timing
6. **Wave 6** — Tests + verification

## Key file
`docs/plans/unified-fix-plan--2026-02-27.md` — has per-issue fix guidance with code snippets

## Critical issues (6)
1. FFmpeg scan cancellation broken (Task.detached)
2. Settings disconnected (@AppStorage not read by VM)
3. Repair job status drift (value-copy never updates)
4. No app-quit handler (zombie ffmpeg)
5. Cancelled scan entry stuck in "Scanning..." forever
6. ScanCoordinator waiter leak (continuation never resumed)
