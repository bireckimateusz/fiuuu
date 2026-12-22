import BackgroundTasks
import UIKit

/// Keeps transfers going after the user leaves the app, for as long as the system allows.
/// iOS 26 shows them as a system activity until they end. Older versions give about half
/// a minute; then the queue stops in order and continues when the app comes back.
@MainActor
final class BackgroundTransfers {
    private let queue: TransferQueue
    private var allowance = UIBackgroundTaskIdentifier.invalid
    private var hasSystemTask = false

    init(queue: TransferQueue) {
        self.queue = queue
        #if compiler(>=6.2)
        if #available(iOS 26, *) { register() }
        #endif
    }

    func enter() {
        guard queue.activeCount > 0 else { return queue.suspend() }
        guard !hasSystemTask, allowance == .invalid else { return }
        allowance = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.hasSystemTask { self.queue.suspend() }
                self.endAllowance()
            }
        }
        Task {
            while queue.activeCount > 0, allowance != .invalid { try? await Task.sleep(for: .seconds(1)) }
            endAllowance()
        }
    }

    func leave() {
        endAllowance()
        queue.wake()
    }

    private func endAllowance() {
        guard allowance != .invalid else { return }
        UIApplication.shared.endBackgroundTask(allowance)
        allowance = .invalid
    }

    /// Has to be called in the foreground, right after the user started a transfer.
    func transfersStarted() {
        #if compiler(>=6.2)
        if #available(iOS 26, *) { requestSystemTask() }
        #endif
    }
}

#if compiler(>=6.2)
@available(iOS 26, *)
extension BackgroundTransfers {
    private var prefix: String { "\(Bundle.main.bundleIdentifier ?? "").transfer" }

    private func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: "\(prefix).*", using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self, let task = task as? BGContinuedProcessingTask else { return task.setTaskCompleted(success: false) }
                self.follow(task)
            }
        }
    }

    private func requestSystemTask() {
        guard !hasSystemTask, UIApplication.shared.applicationState == .active else { return }
        let request = BGContinuedProcessingTaskRequest(
            identifier: "\(prefix).\(UUID().uuidString)",
            title: tr("Transfer plików", "Transferring files"),
            subtitle: fileCount(queue.activeCount)
        )
        // Without a free slot the shorter allowance above still applies.
        request.strategy = .fail
        try? BGTaskScheduler.shared.submit(request)
    }

    private func follow(_ task: BGContinuedProcessingTask) {
        hasSystemTask = true
        var wasStopped = false
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                wasStopped = true
                self?.queue.pauseAll()
            }
        }
        task.progress.totalUnitCount = 1_000
        Task {
            while queue.activeCount > 0, !wasStopped {
                let overall = queue.overall
                task.progress.completedUnitCount = Int64(Double(overall.done) / Double(max(overall.total, 1)) * 1_000)
                task.updateTitle(tr("Transfer plików", "Transferring files"), subtitle: fileCount(queue.activeCount))
                try? await Task.sleep(for: .seconds(1))
            }
            task.progress.completedUnitCount = 1_000
            hasSystemTask = false
            task.setTaskCompleted(success: !wasStopped)
        }
    }
}
#endif
