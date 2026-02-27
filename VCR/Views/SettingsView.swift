import SwiftUI

// MARK: - SettingsView

struct SettingsView: View {
    @AppStorage("autoScanEnabled") private var autoScanEnabled: Bool = true
    @AppStorage("outputMode") private var outputMode: String = OutputMode.sameFolder.rawValue
    @AppStorage("customOutputFolder") private var customOutputFolderPath: String = ""

    @State private var ffmpegVersion: String?
    @State private var ffprobeVersion: String?

    var body: some View {
        TabView {
            generalSettings
                .tabItem { Label("General", systemImage: "gear") }

            toolsSettings
                .tabItem { Label("Tools", systemImage: "wrench") }
        }
        .frame(width: 450, height: 250)
        .task {
            ffmpegVersion = await BundledToolResolver.shared.version(of: .ffmpeg)
            ffprobeVersion = await BundledToolResolver.shared.version(of: .ffprobe)
        }
    }

    // MARK: - General Settings

    private var generalSettings: some View {
        Form {
            Toggle("Auto-scan files on drop", isOn: $autoScanEnabled)

            Picker("Output location:", selection: $outputMode) {
                Text("Same folder as source").tag(OutputMode.sameFolder.rawValue)
                Text("Custom folder").tag(OutputMode.customFolder.rawValue)
            }

            if outputMode == OutputMode.customFolder.rawValue {
                HStack {
                    if customOutputFolderPath.isEmpty {
                        Text("No folder selected")
                            .foregroundStyle(.secondary)
                    } else {
                        Text(customOutputFolderPath)
                            .lineLimit(1)
                            .truncationMode(.head)
                            .help(customOutputFolderPath)
                    }

                    Spacer()

                    Button("Choose...") {
                        chooseOutputFolder()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    // MARK: - Tools Settings

    private var toolsSettings: some View {
        Form {
            toolRow(
                name: "ffmpeg",
                tool: .ffmpeg,
                version: ffmpegVersion
            )

            toolRow(
                name: "ffprobe",
                tool: .ffprobe,
                version: ffprobeVersion
            )
        }
        .formStyle(.grouped)
        .padding()
    }

    // MARK: - Tool Row

    private func toolRow(name: String, tool: BundledTool, version: String?) -> some View {
        LabeledContent(name) {
            VStack(alignment: .trailing, spacing: 4) {
                let available = BundledToolResolver.shared.isAvailable(tool)

                HStack(spacing: 6) {
                    Image(systemName: available ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(available ? .green : .red)

                    Text(available ? "Available" : "Missing")
                        .foregroundStyle(available ? Color.primary : Color.red)
                }

                if let version {
                    Text(version)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .textSelection(.enabled)
                }

                if let path = BundledToolResolver.shared.path(for: tool) {
                    Text(path.path(percentEncoded: false))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .textSelection(.enabled)
                }
            }
        }
    }

    // MARK: - Folder Picker

    private func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.message = "Choose a folder for repaired files"
        panel.prompt = "Select"

        if !customOutputFolderPath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: customOutputFolderPath)
        }

        guard panel.runModal() == .OK, let url = panel.url else { return }
        customOutputFolderPath = url.path(percentEncoded: false)
    }
}
