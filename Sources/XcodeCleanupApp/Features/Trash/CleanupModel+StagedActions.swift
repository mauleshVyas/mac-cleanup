//  CleanupModel+StagedActions.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.

import AppKit
import XcodeCleanupCore

extension CleanupModel {
    var canOpenStagedActions: Bool {
        !isWorking && !isPresentingPrompt && stagedHistoryError == nil
    }

    /// A missing or ambiguous selected receipt must not silently narrow the review.
    var selectedStagedActionItems: [StagedTrashItem] {
        let items = selectedStagedItems
        guard items.count == selectedStagedIDs.count, Set(items.map(\.id)) == selectedStagedIDs else { return [] }
        return items
    }

    /// Opening either menu is read-only. Capture the shown receipts before offering a command.
    func stagedActionItems(for item: StagedTrashItem, selectedItems: [StagedTrashItem]) -> [StagedTrashItem] {
        selectedStagedIDs.contains(item.id) ? selectedItems : [item]
    }

    func presentStagedDeletion(for items: [StagedTrashItem]) {
        guard canOpenStagedActions,
              let review = StagedTrashReview(items: items), review.matches(currentItems: stagedItems) else { return }
        presentedStagedReview = review
    }

    /// Restore is intentionally single-item: the existing review names one original destination.
    func restorableStagedItem(in items: [StagedTrashItem]) -> StagedTrashItem? {
        guard items.count == 1, let item = items.first, item.originalPath?.isEmpty == false,
              item.owner != nil, item.modifiedNanoseconds != nil else { return nil }
        return item
    }

    func revealStagedItems(_ items: [StagedTrashItem]) {
        guard canOpenStagedActions, let review = StagedTrashReview(items: items),
              review.matches(currentItems: stagedItems) else { return }
        guard items.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            showProblem(AppStrings.revealUnavailable)
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting(items.map { URL(fileURLWithPath: $0.path) })
    }
}
