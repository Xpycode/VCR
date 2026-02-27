import SwiftUI

struct FileListView: View {
    @Bindable var viewModel: MainViewModel

    var body: some View {
        VStack(spacing: 0) {
            List(viewModel.entries, selection: $viewModel.selectedFileID) { entry in
                FileRowView(entry: entry)
                    .contextMenu {
                        Button("Scan") {
                            viewModel.scanEntry(id: entry.id)
                        }
                        .disabled(entry.isScanning || entry.scanResult != nil)

                        Button("Remove") {
                            viewModel.removeEntry(id: entry.id)
                        }

                        Divider()

                        if entry.hasRepairableIssues {
                            Button("Queue Repair") {
                                viewModel.queueRepair(for: entry.id)
                            }
                        }
                    }
            }
            .listStyle(.sidebar)

            fileListFooter
        }
    }

    // MARK: - Footer

    @ViewBuilder
    private var fileListFooter: some View {
        HStack {
            let count = viewModel.entries.count
            Text("\(count) \(count == 1 ? "file" : "files")")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            Button("Clear All") {
                viewModel.removeAllEntries()
            }
            .font(.caption)
            .buttonStyle(.borderless)
            .disabled(viewModel.entries.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

// MARK: - FileRowView

private struct FileRowView: View {
    let entry: FileEntry

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    var body: some View {
        HStack(spacing: 8) {
            statusIcon

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.file.fileName)
                    .font(.body)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    Text(Self.byteFormatter.string(fromByteCount: entry.file.fileSize))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if entry.isScanning, let progress = entry.scanProgress {
                        Text("\(Int(progress.percentage * 100))%")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }

            Spacer()

            if entry.issueCount > 0 {
                issueBadge
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Status Icon

    @ViewBuilder
    private var statusIcon: some View {
        if entry.isScanning {
            ProgressView()
                .controlSize(.small)
                .frame(width: 16, height: 16)
        } else if let result = entry.scanResult {
            switch result.status {
            case .healthy:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .warnings:
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
            case .errors:
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.red)
            }
        } else {
            Image(systemName: "circle.dashed")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Issue Badge

    private var issueBadge: some View {
        Text("\(entry.issueCount)")
            .font(.caption2.weight(.medium))
            .monospacedDigit()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(badgeColor.opacity(0.2), in: Capsule())
            .foregroundStyle(badgeColor)
    }

    private var badgeColor: Color {
        guard let result = entry.scanResult else { return .secondary }
        switch result.status {
        case .healthy: return .green
        case .warnings: return .yellow
        case .errors: return .red
        }
    }
}
