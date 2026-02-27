import SwiftUI

// MARK: - RepairQueueView

struct RepairQueueView: View {
    var repairQueue: RepairQueueManager

    var body: some View {
        VStack(spacing: 0) {
            queueHeader

            Divider()

            List(repairQueue.queue) { job in
                RepairJobRow(job: job)
                    .contextMenu {
                        if case .pending = job.status {
                            Button("Remove") {
                                repairQueue.removeJob(id: job.id)
                            }
                        }
                    }
            }
            .listStyle(.inset)

            Divider()

            queueControls
        }
        .frame(minWidth: 400, minHeight: 300)
    }

    // MARK: - Queue Header

    @ViewBuilder
    private var queueHeader: some View {
        VStack(spacing: 8) {
            headerStatusText
                .font(.headline)

            if case .repairing(let progress, let message) = repairQueue.repairState {
                ProgressView(value: progress) {
                    Text("\(Int(progress * 100))%")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                } currentValueLabel: {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .progressViewStyle(.linear)
            }

            if repairQueue.successCount > 0 || repairQueue.failureCount > 0 {
                HStack(spacing: 16) {
                    if repairQueue.successCount > 0 {
                        Label("\(repairQueue.successCount) succeeded", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.caption)
                    }
                    if repairQueue.failureCount > 0 {
                        Label("\(repairQueue.failureCount) failed", systemImage: "xmark.circle.fill")
                            .foregroundStyle(.red)
                            .font(.caption)
                    }
                }
            }
        }
        .padding(12)
    }

    @ViewBuilder
    private var headerStatusText: some View {
        switch repairQueue.repairState {
        case .idle:
            Text("Idle")
                .foregroundStyle(.secondary)

        case .repairing:
            let current = repairQueue.currentIndex + 1
            let total = repairQueue.queue.count
            Text("Repairing \(current) of \(total)")

        case .paused:
            Text("Paused")
                .foregroundStyle(.yellow)

        case .completed(let successCount):
            Text("Completed — \(successCount) repaired")
                .foregroundStyle(.green)

        case .completedWithFailures(let successCount, let failureCount):
            Text("Completed — \(successCount) repaired, \(failureCount) failed")
                .foregroundStyle(.yellow)

        case .error(let message):
            Text("Error: \(message)")
                .foregroundStyle(.red)
        }
    }

    // MARK: - Queue Controls

    private var queueControls: some View {
        HStack(spacing: 12) {
            Button("Start") {
                repairQueue.startProcessing()
            }
            .disabled(startDisabled)

            Button("Cancel") {
                repairQueue.cancelAll()
            }
            .disabled(!repairQueue.repairState.isActive)

            Button("Skip") {
                repairQueue.skipCurrent()
            }
            .disabled(!repairQueue.repairState.isActive)

            Spacer()

            Button("Retry Failed") {
                repairQueue.retryFailed()
            }
            .disabled(!repairQueue.hasFailedRepairs || repairQueue.repairState.isActive)
        }
        .padding(12)
    }

    // MARK: - Helpers

    private var startDisabled: Bool {
        repairQueue.repairState.isActive
            || repairQueue.queue.isEmpty
            || !repairQueue.queue.contains(where: { $0.status == .pending })
    }
}

// MARK: - RepairJobRow

private struct RepairJobRow: View {
    let job: RepairJob

    var body: some View {
        HStack(spacing: 10) {
            statusIndicator
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(job.sourceURL.lastPathComponent)
                        .font(.body)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    strategyBadge
                }

                if case .repairing(let progress) = job.status {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                    Text("\(Int(progress * 100))%")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                if case .failed(let message) = job.status {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }

                Text(job.outputURL.path(percentEncoded: false))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            Spacer()
        }
        .padding(.vertical, 4)
    }

    // MARK: - Status Indicator

    @ViewBuilder
    private var statusIndicator: some View {
        switch job.status {
        case .pending:
            Image(systemName: "circle")
                .foregroundStyle(.secondary)

        case .preparing:
            ProgressView()
                .controlSize(.small)

        case .repairing:
            ProgressView()
                .controlSize(.small)

        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)

        case .failed:
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)

        case .cancelled:
            Text("Cancelled")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Strategy Badge

    private var strategyBadge: some View {
        Text(strategyLabel)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(strategyColor.opacity(0.15), in: Capsule())
            .foregroundStyle(strategyColor)
    }

    private var strategyLabel: String {
        switch job.strategy {
        case .remux: "Remux"
        case .transcode: "Transcode"
        case .cut: "Cut"
        }
    }

    private var strategyColor: Color {
        switch job.strategy {
        case .remux: .blue
        case .transcode: .orange
        case .cut: .purple
        }
    }
}
