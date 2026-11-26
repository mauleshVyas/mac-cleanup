//  AppStrings+StagedActions.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.

import XcodeCleanupCore

extension AppStrings {
    enum StagedActions {
        static let actions = "Actions"
        static let verify = "Recheck Tracked Items"
        static func row(label: String, status: String) -> String { "\(label). \(status)" }
        static func presence(_ state: StagedItemPresence?) -> String {
            switch state {
            case .present: "Still in Trash"
            case .missing: "No longer in Trash"
            case .unverified: "Can’t verify this item"
            case nil: "Checking location…"
            }
        }
        static let deletePermanently = "Delete Permanently…"
        static let restoreOneAtATime = "Restore One Item at a Time"
        static let reviewHint = "Opens an itemized review. Nothing is deleted until you confirm."

        static func menuLabel(for label: String) -> String { "Actions for \(label)" }
        static func summary(count: Int, size: String) -> String { "Selected: \(AppStrings.reviewSummary(itemCount: count, size: size))" }
        static func menuScope(count: Int, size: String) -> String { "Applies to \(AppStrings.reviewSummary(itemCount: count, size: size))" }
        static func deletion(count: Int) -> String { count > 1 ? "Delete \(count) Selected Items Permanently…" : deletePermanently }
        static func reveal(count: Int) -> String { count > 1 ? "Reveal \(count) Selected Items in Finder" : AppStrings.revealInFinder }
    }
}
