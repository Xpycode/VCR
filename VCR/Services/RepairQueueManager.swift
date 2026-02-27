import AVFoundation
import Foundation
import IOKit.pwr_mgt
import Observation
import os

// MARK: - Failed Repair Record

struct FailedRepair: Identifiable, Sendable {
    let id: UUID
    let jobID: UUID
    let fileName: String
    let errorMessage: String
    let timestamp: Date

    init(jobID: UUID, fileName: String, errorMessage: String, timestamp: Date = Date()) {
        self.id = UUID()
        self.jobID = jobID
        self.fileName = fileName
        self.errorMessage = errorMessage
        self.timestamp = timestamp
    }
}

// MARK: - RepairQueueManager

@Observable
@MainActor
final class RepairQueueManager {

    // MARK: - Public State

    /// Overall queue state, observed by the UI.
    private(set) var repairState: RepairState = .idle

    /// Ordered list of repair jobs.
    private(set) var queue: [RepairJob] = []

    /// Index of the job currently being processed.
    private(set) var currentIndex: Int = 0

    /// Number of jobs that completed successfully in the current run.
    private(set) var successCount: Int = 0

    /// Number of jobs that failed after exhausting retries.
    private(set) var failureCount: Int = 0

    /// Detailed records for every failed repair.
    private(set) var failedRepairs: [FailedRepair] = []

    // MARK: - Configuration

    /// Maximum automatic retry attempts per job before recording a failure.
    let maxRetries: Int = 2

    // MARK: - Private State

    private let engine = FFmpegRepairEngine()
    private var isCancelled = false
    private var skipRequested = false
    private var retryCount: [UUID: Int] = [:]
    private var processingTask: Task<Void, Never>?
    private var sleepAssertionID: IOPMAssertionID = 0

    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.vcr", category: "RepairQueue")

    // MARK: - Queue Operations

    /// Append a new job to the end of the queue.
    func addJob(_ job: RepairJob) {
        queue.append(job)
        logger.info("Added job \(job.id) for \(job.sourceURL.lastPathComponent, privacy: .public)")
    }

    /// Remove a job from the queue. Only pending jobs can be removed.
    func removeJob(id: UUID) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        guard case .pending = queue[index].status else {
            logger.warning("Cannot remove job \(id) — status is not pending.")
            return
        }
        queue.remove(at: index)
        // Adjust currentIndex if the removed job was before it.
        if index < currentIndex {
            currentIndex = max(0, currentIndex - 1)
        }
        logger.info("Removed job \(id)")
    }

    /// Begin processing the queue from the current index.
    func startProcessing() {
        guard !queue.isEmpty else {
            logger.info("startProcessing called but queue is empty.")
            return
        }
        guard !repairState.isActive else {
            logger.info("startProcessing called but queue is already active.")
            return
        }

        isCancelled = false
        skipRequested = false
        successCount = 0
        failureCount = 0
        failedRepairs = []
        retryCount = [:]
        currentIndex = 0

        preventSleep()

        processingTask = Task { [weak self] in
            await self?.processQueue()
        }
    }

    /// Cancel the current job and stop processing the rest of the queue.
    func cancelAll() {
        isCancelled = true
        engine.cancel()

        // Mark any in-flight job as cancelled.
        if currentIndex < queue.count {
            queue[currentIndex].status = .cancelled
        }

        processingTask?.cancel()
        processingTask = nil
        allowSleep()

        repairState = .idle
        logger.info("Queue cancelled by user.")
    }

    /// Skip the job currently being processed and move to the next.
    func skipCurrent() {
        guard repairState.isActive else { return }
        skipRequested = true
        engine.cancel()
        logger.info("Skip requested for job at index \(self.currentIndex).")
    }

    /// Re-queue all previously failed jobs and start processing again.
    func retryFailed() {
        guard !failedRepairs.isEmpty else {
            logger.info("retryFailed called but no failed repairs recorded.")
            return
        }
        guard !repairState.isActive else {
            logger.info("retryFailed called but queue is already active.")
            return
        }

        // Collect job IDs that failed.
        let failedJobIDs = Set(failedRepairs.map(\.jobID))

        // Reset matching jobs back to pending.
        for index in queue.indices where failedJobIDs.contains(queue[index].id) {
            queue[index].status = .pending
            queue[index].startedAt = nil
            queue[index].completedAt = nil
        }

        // Build a new queue of only the failed (now pending) jobs.
        let retryJobs = queue.filter { failedJobIDs.contains($0.id) }
        queue = retryJobs

        failedRepairs = []
        retryCount = [:]
        successCount = 0
        failureCount = 0
        currentIndex = 0
        isCancelled = false
        skipRequested = false

        preventSleep()

        logger.info("Retrying \(retryJobs.count) failed jobs.")

        processingTask = Task { [weak self] in
            await self?.processQueue()
        }
    }

    /// Whether there are failed repairs that could be retried.
    var hasFailedRepairs: Bool {
        !failedRepairs.isEmpty
    }

    // MARK: - Queue Processing Loop

    private func processQueue() async {
        // Iterative loop — avoids unbounded async recursion that accumulates
        // suspended task frames across large queues with retries.
        while true {
            // ── Cancellation check ──────────────────────────────────
            if isCancelled {
                repairState = .idle
                allowSleep()
                logger.info("Queue halted — cancellation flag set.")
                return
            }

            // ── Skip check ──────────────────────────────────────────
            if skipRequested {
                skipRequested = false
                if currentIndex < queue.count {
                    queue[currentIndex].status = .cancelled
                    queue[currentIndex].completedAt = Date()
                }
                logger.info("Skipped job at index \(self.currentIndex).")
                currentIndex += 1
                continue
            }

            // ── Queue exhausted ─────────────────────────────────────
            guard currentIndex < queue.count else {
                allowSleep()

                if failureCount == 0 {
                    repairState = .completed(successCount: successCount)
                    logger.info("Queue finished. \(self.successCount) succeeded.")
                } else {
                    repairState = .completedWithFailures(
                        successCount: successCount,
                        failureCount: failureCount
                    )
                    logger.info("Queue finished. \(self.successCount) succeeded, \(self.failureCount) failed.")
                }

                // Auto-reset to idle after 4 seconds.
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(4))
                    guard let self else { return }
                    switch self.repairState {
                    case .completed, .completedWithFailures:
                        self.repairState = .idle
                    default:
                        break
                    }
                }
                return
            }

            // ── Prepare current job ─────────────────────────────────
            let jobIndex = currentIndex
            queue[jobIndex].status = .preparing
            queue[jobIndex].startedAt = Date()

            let job = queue[jobIndex]
            let totalJobs = Double(queue.count)
            let fileName = job.sourceURL.lastPathComponent

            // Compute a rough duration hint from the source (used for progress scaling).
            // The engine may not need it, but we pass it along.
            let duration = await estimatedDuration(for: job.sourceURL)

            // Update overall state to repairing.
            let baseProgress = Double(jobIndex) / totalJobs
            repairState = .repairing(
                progress: baseProgress,
                message: "Job \(jobIndex + 1) of \(queue.count): \(fileName)"
            )

            queue[jobIndex].status = .repairing(progress: 0)

            // ── Execute repair ──────────────────────────────────────
            do {
                let progressHandler: FFmpegRepairEngine.ProgressHandler = { [weak self] jobProgress, message in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        guard self.currentIndex == jobIndex else { return }
                        self.queue[jobIndex].status = .repairing(progress: jobProgress)

                        let overallProgress = (Double(jobIndex) + jobProgress) / totalJobs
                        self.repairState = .repairing(
                            progress: overallProgress,
                            message: "Job \(jobIndex + 1) of \(self.queue.count): \(message)"
                        )
                    }
                }

                try await engine.repair(job: job, duration: duration, progress: progressHandler)

                // ── Success ─────────────────────────────────────────
                queue[jobIndex].status = .completed
                queue[jobIndex].completedAt = Date()
                successCount += 1
                currentIndex += 1
                logger.info("Job \(job.id) completed successfully.")
                continue

            } catch {
                // If the user cancelled the entire queue, stop immediately.
                if isCancelled {
                    queue[jobIndex].status = .cancelled
                    queue[jobIndex].completedAt = Date()
                    repairState = .idle
                    allowSleep()
                    return
                }

                // If skip was requested during the repair, honour it.
                if skipRequested {
                    skipRequested = false
                    queue[jobIndex].status = .cancelled
                    queue[jobIndex].completedAt = Date()
                    logger.info("Skipped job \(job.id) during repair.")
                    currentIndex += 1
                    continue
                }

                // ── Retry logic ─────────────────────────────────────
                let currentRetries = retryCount[job.id] ?? 0

                if currentRetries < maxRetries {
                    retryCount[job.id] = currentRetries + 1
                    let attempt = currentRetries + 2
                    logger.warning("Retrying job \(job.id) (attempt \(attempt) of \(self.maxRetries + 1)): \(error.localizedDescription, privacy: .public)")
                    // Reset job status for retry.
                    queue[jobIndex].status = .pending
                    // Small delay before retry.
                    try? await Task.sleep(for: .milliseconds(500))
                    continue // retry same index
                }

                // ── Max retries exhausted — record failure ──────────
                queue[jobIndex].status = .failed(error.localizedDescription)
                queue[jobIndex].completedAt = Date()

                let failedRepair = FailedRepair(
                    jobID: job.id,
                    fileName: fileName,
                    errorMessage: error.localizedDescription
                )
                failedRepairs.append(failedRepair)
                failureCount += 1

                logger.error("Job \(job.id) failed after \(self.maxRetries + 1) attempts: \(error.localizedDescription, privacy: .public)")

                currentIndex += 1
                continue
            }
        }
    }

    // MARK: - Duration Estimation

    /// Best-effort duration estimate from the source file using AVFoundation.
    /// Returns nil if duration cannot be determined.
    private nonisolated func estimatedDuration(for url: URL) async -> TimeInterval? {
        let asset = AVURLAsset(url: url)
        do {
            let duration = try await asset.load(.duration)
            let seconds = duration.seconds
            return seconds.isFinite ? seconds : nil
        } catch {
            return nil
        }
    }

    // MARK: - Sleep Prevention (IOKit)

    private func preventSleep() {
        guard sleepAssertionID == 0 else { return }
        IOPMAssertionCreateWithName(
            kIOPMAssertionTypeNoDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "VCR is repairing video files" as CFString,
            &sleepAssertionID
        )
        logger.info("Sleep prevention enabled.")
    }

    private func allowSleep() {
        guard sleepAssertionID != 0 else { return }
        IOPMAssertionRelease(sleepAssertionID)
        sleepAssertionID = 0
        logger.info("Sleep prevention released.")
    }
}
