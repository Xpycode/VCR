import Foundation

/// Tracks all spawned `Process` instances so they can be terminated on app quit.
///
/// Uses `NSLock` instead of an actor because `terminateAll()` must be callable
/// synchronously from `applicationWillTerminate`.
final class ProcessTracker: @unchecked Sendable {
    static let shared = ProcessTracker()

    private let lock = NSLock()
    private var processes: [UUID: Process] = [:]

    /// Register a running process for tracking. Returns a tracking ID.
    @discardableResult
    func track(_ process: Process) -> UUID {
        let id = UUID()
        lock.lock()
        processes[id] = process
        lock.unlock()
        return id
    }

    /// Remove a process when it terminates naturally.
    func untrack(id: UUID) {
        lock.lock()
        processes.removeValue(forKey: id)
        lock.unlock()
    }

    /// Terminate all tracked processes. Called synchronously on app quit.
    func terminateAll() {
        lock.lock()
        let active = processes.values.filter { $0.isRunning }
        processes.removeAll()
        lock.unlock()

        for process in active {
            process.terminate()
        }
    }
}
