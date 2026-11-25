//
//  AppStrings+SelectionActions.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.
//

extension AppStrings {
    #if DEBUG
    static let cleanupPreviewOther = "Example package cache"
    static let cleanupPreviewProtected = "Example protected cache"
    #endif
    static let actionsMenu = "Actions"
    static let selectRow = "Select Item"
    static let deselectRow = "Deselect Item"
    static let selectionTip = "Select items using their checkboxes, or right-click an item for actions."
    static let permanentStepTitle = "Move to Trash before permanent deletion?"
    static let permanentStepDetail = "First, move the items below to Trash. If every move succeeds, you’ll see a separate confirmation to delete those items permanently. Cancel there to leave them in Trash."
    static let stageAndContinue = "Move to Trash and Continue"
    static let moveOne = "Move This Item to Trash"
    static let permanentHandoffStopped = "Permanent deletion did not start. Not every reviewed item had a verified move to Trash. Any items that were moved remain in Trash."
    static func actionsFor(_ label: String) -> String { "Actions for \(label)" }
    static func selectedScope(_ count: Int) -> String { "\(count) selected across categories" }
    static func trashAction(_ count: Int) -> String { count == 1 ? "Move to Trash…" : "Move \(count) Items to Trash…" }
    static func permanentAction(_ count: Int) -> String { count == 1 ? "Delete Permanently…" : "Delete \(count) Items Permanently…" }
    static func mixedAction(_ count: Int) -> String { "Review Cleanup for \(count) Items…" }
}
