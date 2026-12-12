import BackgroundTasks
import Foundation
import Photos

/// Periodic background auto-sort via BGAppRefreshTask (iOS decides exactly when it runs).
enum BackgroundSorter {
    static let identifier = "com.bobbymedia.mediasort.autosort"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handle(refresh)
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func handle(_ task: BGAppRefreshTask) {
        schedule()
        let work = Task { @MainActor in
            let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if SharedStore.shared.reload().autoSort && (status == .authorized || status == .limited) {
                let organizer = MediaOrganizer.shared
                organizer.auth = status
                await organizer.applyPending()
                await organizer.sortNew(method: .background)
            }
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = {
            work.cancel()
        }
    }
}
