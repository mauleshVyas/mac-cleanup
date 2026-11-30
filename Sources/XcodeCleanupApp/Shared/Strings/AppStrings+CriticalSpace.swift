//  AppStrings+CriticalSpace.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 27/11/2026.

extension AppStrings {
    static let criticalSpaceTitle = "Less than 1 GB of disk space left"
    static let criticalReviewAction = menuReviewSafe
    static let criticalScanPrompt = "Open to scan this volume for rebuildable items. Nothing is removed without your review."
    static let criticalCheckAgain = "The last scan found no safe items for this volume. Open to check again."
    static let criticalRebuildableItem = "Rebuildable item"
    static func criticalSuggestion(_ label: String, size: String, count: Int) -> String {
        count == 1 ? "Safe to rebuild: \(label) (\(size)). Open to review your cleanup options."
            : "\(count) safe items to review, including \(label) (\(size))."
    }
    static let criticalReviewBlocked = "Safe cleanup is paused. Check your saved rules and Trash history before starting a new review."
    static let criticalUnknownCapacity = "The current free space or volume could not be verified. No cleanup was selected."
    static let criticalRecovered = "Free space is back to 1 GB or more. No cleanup was selected."
    static let criticalNoItems = "No rebuildable items could be safely suggested on this volume. Nothing was selected."
    static let criticalReviewTitle = "Review Safe Items"
    static let criticalReviewDetail = "Moving to Trash alone doesn’t free space. Delete Permanently… moves the checked items to Trash, then asks you to confirm deletion here. Cancel there to keep them in Trash."
    static let criticalItemsSection = "Rebuildable items on this volume"
    static let criticalItemsMessage = "Uncheck anything you want to keep in place."
    static let criticalAlertSettings = "While Mac Cleanup is running, you’ll also get one alert below 1 GB, even if an earlier warning was sent. Open it to review safe items. Nothing is deleted automatically."
}
