import BackgroundTasks
import Foundation

@MainActor
enum BackgroundRefreshScheduler {
    static let taskIdentifier = "com.zikl.servermonito.app.refresh"
    private static var isRegistered = false

    static func register(handler: @escaping @MainActor () async -> Bool) {
        guard !isRegistered else { return }
        isRegistered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: taskIdentifier,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }

            let operation = Task { @MainActor in
                schedule()
                let succeeded = await handler()
                refreshTask.setTaskCompleted(success: succeeded && !Task.isCancelled)
                schedule()
            }
            refreshTask.expirationHandler = {
                operation.cancel()
            }
        }
    }

    static func schedule() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskIdentifier)
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Background refresh is optional and may be disabled by the system.
        }
    }
}
