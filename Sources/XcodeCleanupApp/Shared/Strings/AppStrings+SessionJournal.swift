//  Created by Maulesh Vyas on 26/11/2026.
extension AppStrings {
    static let sessionHistory = "Cleanup History"
    static let journalDetail = "The last 50 operations on this Mac. Space readings are observations for the whole volume, not a promise of space freed."
    static let journalEmpty = "No operations recorded yet. Earlier cleanups aren't reconstructed from Trash."
    static let journalUnreadable = "Saved history couldn't be read. New results are shown for this run only; the saved history hasn't been overwritten."
    static let moveSession = "Cleanup"
    static let permanentSession = "Permanent deletion"
    static let restoreSession = "Restore"
    static let journalInterrupted = "Operation reported a problem"
    static let restoreStopped = "Restore stopped"
    static let batchChanged = "The reviewed Trash items no longer match their receipts. Recheck Staged in Trash before trying again."
    static let checkRestore = "Checking original locations…"
    static let batchTitle = "Review Session Restore"
    static let batchNote = "Confirm the source and original location for each item. Nothing is overwritten. If an item changes during restore, the remaining items stay in Trash."
    static let batchConfirm = "Restore Reviewed Items"
    static func reviewRestore(_ count: Int) -> String { "Review Restore (\(count))…" }
    static func restoredCount(_ count: Int) -> String { "Restored: \(count)" }
    static func restoreCounts(_ restored: Int, _ remaining: Int) -> String { "Restored: \(restored) · Not completed: \(remaining)" }
    static func originalLocation(_ path: String) -> String { "Original location: \(path)" }
    static func trashLocation(_ path: String) -> String { "Trash location: \(path)" }
}
