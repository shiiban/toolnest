import SwiftUI
import Observation

/// Maps a single step's 0…1 progress into the overall job progress.
struct Reporter: Sendable {
    let handler: @Sendable (Double) -> Void
    func callAsFunction(_ fraction: Double) { handler(fraction) }
    static let none = Reporter { _ in }

    /// A reporter for step `index` of `count` equal steps.
    func step(_ index: Int, of count: Int) -> Reporter {
        let base = Double(index) / Double(max(count, 1))
        let span = 1.0 / Double(max(count, 1))
        return Reporter { f in handler(base + f.clamped(0, 1) * span) }
    }
}

@MainActor @Observable
final class Job: Identifiable {
    enum Status: Equatable {
        case running
        case finished(URL?)
        case failed(String)
        case cancelled
    }

    let id = UUID()
    let toolID: ToolID
    let title: String
    let started = Date()
    var progress: Double?
    var detail: String = ""
    var status: Status = .running
    fileprivate var task: Task<Void, Never>?

    init(toolID: ToolID, title: String) {
        self.toolID = toolID
        self.title = title
    }

    var isRunning: Bool { status == .running }

    func cancel() { task?.cancel() }

    nonisolated func report(_ fraction: Double) {
        Task { @MainActor in self.progress = fraction.clamped(0, 1) }
    }

    nonisolated func note(_ text: String) {
        Task { @MainActor in self.detail = text }
    }

    nonisolated var reporter: Reporter { Reporter { [weak self] f in self?.report(f) } }
}

/// Runs tool work in the background so you can keep using other tools. Progress shows in the sidebar and Dock.
@MainActor @Observable
final class JobCenter {
    static let shared = JobCenter()
    private(set) var jobs: [Job] = []

    var active: [Job] { jobs.filter(\.isRunning) }

    /// Starts a job. `work` returns the folder or file to reveal when it finishes.
    @discardableResult
    func start(_ tool: ToolID, title: String? = nil, work: @escaping @Sendable (Job) async throws -> URL?) -> Job {
        let job = Job(toolID: tool, title: title ?? tool.tool.name)
        jobs.insert(job, at: 0)
        if jobs.count > 30 { jobs.removeLast(jobs.count - 30) }
        updateDock()
        job.task = Task {
            do {
                let result = try await work(job)
                job.status = .finished(result)
                job.progress = 1
                if let result, SettingsStore.shared.revealWhenDone {
                    NSWorkspace.shared.activateFileViewerSelecting([result])
                }
                Notifier.post(title: "\(job.title) finished", body: result?.lastPathComponent ?? "Done")
            } catch is CancellationError {
                job.status = .cancelled
            } catch {
                job.status = .failed(error.localizedDescription)
                Notifier.post(title: "\(job.title) failed", body: error.localizedDescription)
            }
            self.updateDock()
        }
        return job
    }

    func clearFinished() {
        jobs.removeAll { !$0.isRunning }
    }

    private func updateDock() {
        let count = active.count
        NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
    }
}

enum Notifier {
    @MainActor
    static func post(title: String, body: String) {
        // Only notify when the app isn't frontmost; the in-app job list already shows status.
        guard !NSApp.isActive else { return }
        NSApp.requestUserAttention(.informationalRequest)
    }
}
