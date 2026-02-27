import Foundation

enum RepairState: Sendable, Equatable {
    case idle
    case repairing(progress: Double, message: String)
    case paused
    case completed(successCount: Int)
    case completedWithFailures(successCount: Int, failureCount: Int)
    case error(message: String)

    var isActive: Bool {
        switch self {
        case .repairing: return true
        default: return false
        }
    }
}
