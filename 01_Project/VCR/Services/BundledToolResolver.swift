import Foundation

enum BundledTool: String, CaseIterable, Sendable {
    case ffmpeg
    case ffprobe
}

struct BundledToolResolver: Sendable {
    static let shared = BundledToolResolver()

    /// Resolves the path for a bundled tool.
    /// 1. First checks the app bundle's Resources directory
    /// 2. Falls back to Homebrew paths (/opt/homebrew/bin, /usr/local/bin)
    func path(for tool: BundledTool) -> URL? {
        // 1. Check app bundle Resources
        if let bundledPath = Bundle.main.url(forResource: tool.rawValue, withExtension: nil) {
            // Verify the file is actually executable
            if FileManager.default.isExecutableFile(atPath: bundledPath.path) {
                return bundledPath
            }
        }

        // 2. Homebrew fallback
        return homebrewPath(for: tool)
    }

    func isAvailable(_ tool: BundledTool) -> Bool {
        path(for: tool) != nil
    }

    /// Validates that required tools are available. Returns nil if all good,
    /// or an error message describing what's missing.
    func validateRequiredTools() -> String? {
        var missing: [String] = []
        for tool in BundledTool.allCases {
            if !isAvailable(tool) {
                missing.append(tool.rawValue)
            }
        }
        if missing.isEmpty { return nil }
        return "Missing required tools: \(missing.joined(separator: ", ")). Check that ffmpeg is bundled in the app or installed via Homebrew."
    }

    /// Returns the version string of a tool, or nil if unavailable.
    func version(of tool: BundledTool) async -> String? {
        guard let toolPath = path(for: tool) else { return nil }

        let process = Process()
        process.executableURL = toolPath
        process.arguments = ["-version"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe() // discard stderr

        do {
            let output: String? = try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { _ in
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    let result = String(data: data, encoding: .utf8)?
                        .components(separatedBy: .newlines)
                        .first
                    continuation.resume(returning: result)
                }

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            return output
        } catch {
            return nil
        }
    }

    // MARK: - Private

    private func homebrewPath(for tool: BundledTool) -> URL? {
        let paths = [
            "/opt/homebrew/bin/\(tool.rawValue)",   // Apple Silicon
            "/usr/local/bin/\(tool.rawValue)"        // Intel
        ]

        for path in paths {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.isExecutableFile(atPath: path) {
                return url
            }
        }

        return nil
    }
}
