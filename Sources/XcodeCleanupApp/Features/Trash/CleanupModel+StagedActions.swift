//  CleanupModel+StagedActions.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.

import AppKit
import XcodeCleanupCore

extension CleanupModel {
    var verifiedStagedCount: Int? {
        guard stagedHistoryError == nil, stagedItems.allSatisfy({ stagedInventory.states[$0] != nil }) else { return nil }
        return stagedItems.filter { stagedInventory.states[$0] == .present }.count
    }

    var canOpenStagedActions: Bool {
        !isWorking && !isPresentingPrompt && stagedHistoryError == nil
    }

    /// A missing or ambiguous selected receipt must not silently narrow the review.
    var selectedStagedActionItems: [StagedTrashItem] {
        let items = selectedStagedItems
        guard items.count == selectedStagedIDs.count, Set(items.map(\.id)) == selectedStagedIDs,
              items.allSatisfy({ stagedInventory.states[$0] == .present }) else { return [] }
        return items
    }

    /// Opening either menu is read-only. Capture the shown receipts before offering a command.
    func stagedActionItems(for item: StagedTrashItem, selectedItems: [StagedTrashItem]) -> [StagedTrashItem] {
        guard stagedInventory.states[item] == .present else { return [] }
        return selectedStagedIDs.contains(item.id) ? selectedItems : [item]
    }

    func presentStagedDeletion(for items: [StagedTrashItem]) {
        guard canOpenStagedActions,
              let review = StagedTrashReview(items: items), review.matches(currentItems: stagedItems),
              stagedInventory.recheck(items) else { return }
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
              review.matches(currentItems: stagedItems), stagedInventory.recheck(items) else { return }
        guard items.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            showProblem(AppStrings.revealUnavailable)
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting(items.map { URL(fileURLWithPath: $0.path) })
    }
}
