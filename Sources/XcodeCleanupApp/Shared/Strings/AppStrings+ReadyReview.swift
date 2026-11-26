//  Created by Maulesh Vyas on 26/11/2026.
extension AppStrings {
    static let readyAlertTitle = "A busy item is ready for review"
    static let qaWatchAlert = "Mac Cleanup Fixture: the synthetic watched item can be reviewed. No real files are used."
    static let readyAlertBody = "The latest idle check found that a watched item can be reviewed. Open to check it again. Nothing has been moved."
    static let reviewWatchedItem = "Review Item"
    static let notifyWhenReady = "Notify When Ready"
    static let stopWatching = "Stop Watching"
    static let watchedItems = "Watched Items"
    static let watchDetail = "Watches last seven days. Scheduled checks look for the same unchanged item. An alert opens a new review; it never starts cleanup."
    static let watchPaused = "To receive these alerts, enable scheduled checks and notifications in Settings and allow Mac Cleanup notifications in macOS."
    static let watchLimit = "Your watch list is full. Remove a watch in Settings → Notifications to add another."
    static let alreadyNotified = "Alert sent"
    static let waitingForIdle = "Waiting for an idle check"
    static let readyUnavailable = "This watched item is no longer available for review. Nothing was moved."
    static func watchAction(_ action: String, label: String) -> String { "\(action): \(label)" }
}
