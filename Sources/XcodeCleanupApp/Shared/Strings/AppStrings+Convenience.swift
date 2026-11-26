//
//  AppStrings+Convenience.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import XcodeCleanupCore

extension AppStrings {
    static let settings = "Settings…"
    static let generalSettings = "General"
    static let retentionSettings = "Test Bundles"
    static let exclusionsSettings = "Exclusions"
    static let appearanceSettings = "Menu Bar & Startup"
    static let showSpaceInMenu = "Show free space beside the menu-bar icon"
    static let launchAtLogin = "Open Mac Cleanup at login"
    static let loginApproval = "Approval is needed in System Settings → General → Login Items."
    static let openLoginSettings = "Open Login Items"
    static let scheduledChecks = "Scheduled Checks"
    static let enableChecks = "Check for cleanup opportunities while idle"
    static let checkInterval = "Check every"
    static let scheduledDetail = "While the app is running, checks wait until Mac Cleanup is in the background, no selection or review is open, and developer tools are idle. Checks never move or delete files."
    static let notificationsSettings = "Storage Notifications"
    static let enableNotifications = "Notify about low space and scheduled scan results"
    static let lowSpaceThreshold = "Warn below"
    static let notificationCooldown = "Wait between notifications"
    static let notificationsDenied = "Notifications are not allowed. Enable Mac Cleanup in System Settings → Notifications, then turn this option on again."
    static let notificationsRevoked = "Notifications are disabled in System Settings. No alerts will be delivered."
    static let openNotificationSettings = "Open Notification Settings"
    static let keepLatestBundles = "Keep newest completed bundles per project"
    static let minimumBundleAge = "Only suggest bundles older than"
    static let retentionDetail = "Applies to MobileBuildMCP and XcodeBuildMCP test products. The newest completed bundles stay available for reuse. Incomplete bundles and active tools remain protected. Cleanup still requires your itemized approval."
    static let retentionApplyNote = "Retention changes apply to the next scan. Run a fresh scan to update cleanup suggestions."
    static let policyChanged = "Cleanup rules changed. Run a fresh scan before reviewing cleanup."
    static let excludeFolder = "Exclude Folder"
    static let addExcludedFolder = "Add Folder…"
    static let removeExclusion = "Remove Exclusion"
    static let exclusionMessage = "Choose a folder that Mac Cleanup should never suggest for removal."
    static let exclusionsDetail = "Excluded folders, their contents, and cleanup candidates containing them are omitted from results. This does not grant access to new locations."
    static let noExclusions = "No excluded folders"
    static let neverSuggest = "Never Suggest This Location"
    static let backgroundCheckSkipped = "Scheduled check deferred"
    static let lowSpaceTitle = "Your Mac is running low on space"
    static let cleanupSuggestionTitle = "Cleanup opportunities are ready to review"
    static let scanEstimateNote = "Cleanup estimates are from the scan below; free space is live."
    static let liveStorageUnknown = "Live free space is unavailable. No low-space alert is sent without a valid reading."
    static let stillInTrash = "Verified in Trash · size at last scan"
    static let reviewStagedDeletion = "Review Selected Deletion…"
    static let stagedReviewTitle = "Review Permanent Deletion"
    static let stagedReviewMessage = "Only the exact items below will be permanently deleted. Other Trash contents stay untouched. This cannot be undone."
    static let restore = "Restore…"
    static let restoreTitle = "Restore Item"
    static let restoreConfirm = "Restore to Original Location"
    static let restoreMessage = "The item will return to the original location below. Nothing will be overwritten or merged. Quit apps that use this location first."
    static let restoreUnavailable = "The original location was not recorded. Use Reveal in Finder to restore this older item manually."
    static let originalLocation = "Original Location"
    static let restoring = "Checking the original location and restoring the item…"
    static let legacyCleanupSession = "Earlier cleanup"
    static let selectStaged = "Select staged item"
    static let trashAccounting = "Sizes are recorded estimates, not guaranteed recovered space. Moving files to Trash does not free space. Restore keeps them recoverable; permanent deletion is a separate, reviewed action."
    static let stagedSelectionChanged = "The selected Trash receipts changed. Review them again before continuing."

    static func hours(_ count: Int) -> String { count == 1 ? "1 hour" : "\(count) hours" }
    static func bundles(_ count: Int) -> String { count == 1 ? "1 bundle" : "\(count) bundles" }
    static func thresholdGB(_ count: Int) -> String { "\(count) GB" }
    static func scanTimestamp(_ date: String) -> String { "Last scan: \(date)" }
    static func backgroundCheckComplete(_ date: String) -> String { "Read-only check complete. \(date)" }
    static func backgroundCheckDeferred(_ reason: String) -> String { "Scheduled check deferred. \(reason)" }
    static func loginFailed(_ reason: String) -> String { "Login preference could not be changed. \(reason)" }
    static func notificationFailed(_ reason: String) -> String { "Storage notification could not be configured or delivered. \(reason)" }
    static func lowSpaceMessage(_ size: String) -> String { "\(size). Open Mac Cleanup to review cleanup opportunities. Nothing is deleted automatically." }
    static func cleanupSuggestionMessage(_ size: String) -> String { "The latest scan found \(size) of rebuildable candidates. Open Mac Cleanup to review; estimated sizes are not guaranteed recovered space." }
    static func removeExclusionLabel(_ path: String) -> String { "Remove exclusion for \(path)" }
    static func cleanupSession(_ date: String) -> String { "Cleanup on \(date)" }
    static func restored(_ path: String) -> String { "Restored to \(path). No files were overwritten." }
    static func selectStagedLabel(_ label: String) -> String { "Select \(label) for permanent deletion" }
    static func restoreLabel(_ label: String) -> String { "Restore \(label)" }
    static let unavailableChange = "Unavailable"
    static func freeSpaceChange(before: UInt64?, after: UInt64?) -> String {
        guard let before, let after else { return unavailableChange }
        if before == after { return unchangedSize }
        return after > before ? "+\(StorageFormat.preciseBytes(after - before))" : "−\(StorageFormat.preciseBytes(before - after))"
    }
}
