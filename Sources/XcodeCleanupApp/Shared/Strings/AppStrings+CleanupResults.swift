//
//  AppStrings+CleanupResults.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//
import Foundation

extension AppStrings {
    static let cleanupResults = "Cleanup Results"
    static let cleanupSkippedTitle = "Busy items were left in place"
    static let cleanupStoppedTitle = "Cleanup stopped safely"
    static let cleanupFinishedTitle = "Cleanup finished"
    static let cleanupBusyReview = "Trash items that become busy will be skipped. Other approved items can still move to Trash. Changed identities or unverifiable safety checks stop the operation."
    static let cleanupMovedSection = "Moved to Trash"
    static let cleanupDeletedSection = "Permanently deleted"
    static let cleanupSkippedSection = "Skipped — left in place"
    static let cleanupUnfinishedSection = "Not completed"
    static let cleanupAbsentSection = "Already absent — not deleted by this cleanup"
    static let receiptFreeChange = "Available space change"
    static let receiptObserved = "These readings are for the whole volume. Other apps and macOS can change available space during cleanup."
    static let receiptUnmeasured = "Not measured"
    static let receiptTrashNote = "Items in Trash still use disk space."
    static func receiptScanSize(_ size: String) -> String { "\(size) at last scan" }
    static func receiptReadings(before: String, after: String) -> String { "Before: \(before)  ·  After: \(after)" }
    static let cleanupWarningsSection = "What needs attention"
    static let cleanupSkippedNextSteps = "Close the owning app normally or wait for its work to finish, then rescan. Simulator services can keep logs open even after the Simulator window closes. Do not force-quit services just to clean logs. Skipped items are never retried automatically."
    static let cleanupNothingMoved = "No items were moved or deleted."
    static let cleanupNoConfirmedMoves = "No completed moves or deletions were reported. Rescan to verify the current state."
    static let cleanupRescanFirst = "Rescan and review a fresh selection before another cleanup."
    static let cleanupRefreshing = "Refreshing the results list. You can close this receipt."
    static let cleanupRefreshed = "The results list is up to date. This receipt records the earlier cleanup."
    static let cleanupStaleAudit = "The scan returned the inventory from before cleanup. Rescan to see current files."
    static func cleanupRefreshFailed(_ reason: String) -> String { "The results list couldn't be refreshed. \(reason)" }
    static let cleanupDone = "Done"
    static let recoverSelection = "Rescan & Review Unfinished Items…"
    static let recoveryEmpty = "Nothing to retry. No unchanged, eligible items from the previous review were found."
    static let recoveryUnavailable = "The scan context changed. Make a fresh selection before cleanup."
    static func recoveredSelection(_ count: Int, _ previous: Int) -> String {
        "\(count) of \(previous) previously reviewed items still qualify. Completed, busy, missing or changed items are not selected. Nothing has been retried."
    }
    static let cleanupRescan = "Rescan Before Cleanup"
    static let cleanupShowTrash = "View Staged Items"
    static let cleanupViewResults = "View Cleanup Results"
    static let cleanupNotCompletedDetail = "The operation stopped before this item was confirmed complete."
    static let cleanupPreviewLabel = "Test preview — no cleanup is performed."
    #if DEBUG
    static let cleanupPreviewCache = "Example completed build cache"
    static let cleanupPreviewLog = "Example active simulator log"
    static let cleanupPreviewPending = "Example changed item"
    static let cleanupPreviewBusy = "A background service is writing to this log. It was left untouched."
    static let cleanupPreviewFailure = "The next item changed identity. Remaining items were not moved."
    #endif

    static func cleanupResultCounts(moved: Int, deleted: Int, skipped: Int, unfinished: Int, absent: Int = 0) -> String {
        let parts = [("Moved to Trash", moved), ("Permanently deleted", deleted), ("Skipped", skipped),
                     ("Not completed", unfinished), ("Already absent", absent)]
            .filter { $0.1 > 0 }.map { "\($0.0): \($0.1)" }
        return parts.isEmpty ? cleanupNoConfirmedMoves : parts.joined(separator: " · ")
    }
}
