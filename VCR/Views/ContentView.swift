import SwiftUI
import UniformTypeIdentifiers

// MARK: - ContentView

struct ContentView: View {

    @State private var viewModel = MainViewModel()

    /// Tracks whether the drop zone is currently targeted.
    @State private var isDropTargeted = false

    var body: some View {
        NavigationSplitView {
            FileListView(viewModel: viewModel)
        } detail: {
            if let entry = viewModel.selectedEntry {
                ScanDetailView(entry: entry, viewModel: viewModel)
            } else {
                DropZoneView(viewModel: viewModel)
            }
        }
        .navigationSplitViewColumnWidth(min: 250, ideal: 300, max: 400)
        .toolbar { toolbarContent }
        .safeAreaInset(edge: .bottom) { repairStatusBar }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop)
        .alert("Tool Error", isPresented: toolErrorBinding) {
            Button("OK", role: .cancel) {
                viewModel.toolError = nil
            }
        } message: {
            Text(viewModel.toolError ?? "An unknown error occurred.")
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                openFilePanel()
            } label: {
                Label("Add Files", systemImage: "plus")
            }
        }

        ToolbarItem(placement: .principal) {
            Text(viewModel.scanProgress)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                viewModel.scanAllPending()
            } label: {
                Label("Scan All", systemImage: "magnifyingglass")
            }
            .disabled(scanAllDisabled)
            .help("Scan all pending files")

            Button {
                viewModel.queueAllRepairs()
                viewModel.startRepairs()
            } label: {
                Label("Repair All", systemImage: "wrench.and.screwdriver")
            }
            .disabled(repairAllDisabled)
            .help("Queue and repair all files with issues")

            repairQueueIndicator
        }
    }

    // MARK: - Repair Status Bar

    @ViewBuilder
    private var repairStatusBar: some View {
        switch viewModel.repairQueue.repairState {
        case .repairing(let progress, let message):
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 12) {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: .infinity)

                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Button("Cancel", role: .destructive) {
                        viewModel.repairQueue.cancelAll()
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.bar)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))

        case .completedWithFailures(let successCount, let failureCount):
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text("\(successCount) repaired, \(failureCount) failed")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if viewModel.repairQueue.hasFailedRepairs {
                        Button("Retry Failed") {
                            viewModel.repairQueue.retryFailed()
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.bar)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))

        default:
            EmptyView()
        }
    }

    // MARK: - Repair Queue Toolbar Indicator

    @ViewBuilder
    private var repairQueueIndicator: some View {
        switch viewModel.repairQueue.repairState {
        case .repairing(let progress, _):
            ProgressView(value: progress)
                .progressViewStyle(.circular)
                .controlSize(.small)
                .help("Repairs in progress: \(Int(progress * 100))%")

        case .completed(let count):
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .help("\(count) repairs completed successfully")

        case .completedWithFailures(let s, let f):
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .help("\(s) succeeded, \(f) failed")

        case .error(let message):
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
                .help("Repair error: \(message)")

        default:
            EmptyView()
        }
    }

    // MARK: - Computed Helpers

    private var scanAllDisabled: Bool {
        viewModel.entries.isEmpty
            || viewModel.isScanning
            || viewModel.entries.allSatisfy { $0.scanResult != nil || $0.isScanning }
    }

    private var repairAllDisabled: Bool {
        viewModel.entries.isEmpty
            || viewModel.repairQueue.repairState.isActive
            || !viewModel.entries.contains(where: \.hasRepairableIssues)
    }

    /// Two-way binding that converts the optional `toolError` to a `Bool`.
    private var toolErrorBinding: Binding<Bool> {
        Binding<Bool>(
            get: { viewModel.toolError != nil },
            set: { isPresented in
                if !isPresented {
                    viewModel.toolError = nil
                }
            }
        )
    }

    // MARK: - File Open Panel

    private func openFilePanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [
            .movie,
            .mpeg4Movie,
            .quickTimeMovie,
            .avi,
            .mpeg2Video,
        ]
        panel.message = "Select video files or folders to scan for corruption"
        panel.prompt = "Add"

        guard panel.runModal() == .OK else { return }
        viewModel.addFiles(urls: panel.urls)
    }

    // MARK: - Drag and Drop

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var accepted = false

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(
                    forTypeIdentifier: UTType.fileURL.identifier,
                    options: nil
                ) { item, _ in
                    guard let data = item as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil)
                    else { return }

                    Task { @MainActor in
                        viewModel.addFiles(urls: [url])
                    }
                }
            }
        }

        return accepted
    }
}
