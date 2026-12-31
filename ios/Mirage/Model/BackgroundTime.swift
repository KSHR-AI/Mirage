import BackgroundTasks
import UIKit

/// Keeps Mirage running after the person leaves it while a game is made.
///
/// iOS 26 lets work someone started carry on, and shows its progress outside
/// the app, where it can also be stopped. Earlier versions, and iOS 26 when it
/// is short of resources, allow about 30 seconds.
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    private var finish: (Bool) -> Void = { _ in }
    private var report: (Double, String) -> Void = { _, _ in }

    /// The person stopped it from outside the app, or iOS had to.
    private let onStop: () -> Void

    /// About 30 seconds. With a title, as long as iOS allows.
    init(title: String? = nil, onStop: @escaping () -> Void = {}) {
        self.onStop = onStop
        // iOS terminates an app that still holds this when the time is up, so
        // it is given back then.
        id = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.giveBack() }
        }
        if #available(iOS 26, *), let title { carryOn(title: title) }
    }

    /// - Parameter done: From 0 to 1. iOS stops tasks that seem stuck.
    func update(_ done: Double, _ text: String) { report(done, text) }

    func end(success: Bool = true) {
        finish(success)
        finish = { _ in }
        report = { _, _ in }
        giveBack()
    }

    private func giveBack() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }

    @available(iOS 26, *)
    private func carryOn(title: String) {
        let name = "com.mirageml.mirage.make.\(UUID().uuidString)"
        BGTaskScheduler.shared.register(forTaskWithIdentifier: name, using: .main) { [weak self] task in
            nonisolated(unsafe) let task = task
            MainActor.assumeIsolated {
                guard let self, let task = task as? BGContinuedProcessingTask else {
                    return task.setTaskCompleted(success: false)
                }
                task.progress.totalUnitCount = 1000
                task.expirationHandler = { [weak self] in
                    Task { @MainActor in
                        self?.end(success: false)
                        self?.onStop()
                    }
                }
                self.report = { done, text in
                    task.progress.completedUnitCount = Int64(min(max(done, 0), 1) * 1000)
                    if task.subtitle != text { task.updateTitle(title, subtitle: text) }
                }
                self.finish = { success in
                    if success { task.progress.completedUnitCount = 1000 }
                    task.setTaskCompleted(success: success)
                }
            }
        }
        let request = BGContinuedProcessingTaskRequest(identifier: name, title: title, subtitle: Step.dreaming.title)
        request.strategy = .fail
        try? BGTaskScheduler.shared.submit(request)
    }
}
