//  AppStrings+CriticalSpace.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 27/11/2026.

extension AppStrings {
    static let criticalSpaceTitle = "Less than 1 GB of disk space left"
    static let criticalReviewAction = menuReviewSafe
    static let criticalScanPrompt = "Open to scan this volume for rebuildable items. You choose whether to move them to Trash."
    static let criticalCheckAgain = "The last scan found no safe items for this volume. Open to check again."
    static let criticalRebuildableItem = "Rebuildable item"
    static func criticalSuggestion(_ label: String, size: String, count: Int) -> String {
        count == 1 ? "Safe to rebuild: \(label) (\(size)). Open to review before moving it to Trash."
            : "\(count) safe items to review, including \(label) (\(size))."
    }
    static let criticalReviewBlocked = "Safe cleanup is paused. Check your saved rules and Trash history before starting a new review."
    static let criticalUnknownCapacity = "The current free space or volume could not be verified. No cleanup was selected."
    static let criticalRecovered = "Free space is back to 1 GB or more. No cleanup was selected."
    static let criticalNoItems = "No rebuildable items could be safely suggested on this volume. Nothing was selected."
    static let criticalReviewDetail = "Only rebuildable items on the low-space volume are included. Moving them to Trash does not free the space yet. Review Staged in Trash afterward if you want to reclaim it."
    static let criticalAlertSettings = "While Mac Cleanup is running, you’ll also get one alert below 1 GB, even if an earlier warning was sent. Open it to review safe items. Nothing is deleted automatically."
}
