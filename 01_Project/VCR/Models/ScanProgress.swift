import Foundation

enum ScanPhase: String, Sendable {
    case loading
    case inspectingContainer
    case analyzingVideo
    case analyzingAudio
    case complete
}

struct ScanProgress: Sendable, Equatable {
    let currentFrame: Int
    let estimatedTotalFrames: Int?
    let phase: ScanPhase
    let startTime: Date

    var percentage: Double {
        guard let total = estimatedTotalFrames, total > 0 else { return 0 }
        return min(1.0, Double(currentFrame) / Double(total))
    }

    var elapsed: TimeInterval {
        Date().timeIntervalSince(startTime)
    }

    var framesPerSecond: Double {
        guard elapsed > 0 else { return 0 }
        return Double(currentFrame) / elapsed
    }
}
