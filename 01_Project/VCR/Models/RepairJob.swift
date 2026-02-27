import Foundation

enum RepairStrategy: String, Sendable {
    case remux
    case transcode
    case cut
}

enum RepairJobStatus: Sendable, Equatable {
    case pending
    case preparing
    case repairing(progress: Double)
    case completed
    case failed(String)
    case cancelled
}

struct RepairJob: Identifiable, Sendable, Equatable {
    let id: UUID
    let fileID: UUID
    let sourceURL: URL
    let outputURL: URL
    let strategy: RepairStrategy
    var status: RepairJobStatus
    var startedAt: Date?
    var completedAt: Date?

    init(
        fileID: UUID,
        sourceURL: URL,
        outputURL: URL,
        strategy: RepairStrategy = .remux
    ) {
        self.id = UUID()
        self.fileID = fileID
        self.sourceURL = sourceURL
        self.outputURL = outputURL
        self.strategy = strategy
        self.status = .pending
    }
}
