//  Created by Maulesh Vyas on 26/11/2026.
import Foundation
import XcodeCleanupCore

extension CleanupModel {
    func remainingReceipts(in session: String) -> [StagedTrashItem] {
        stagedItems.filter { $0.cleanupSessionID == session }
    }

    func reviewSessionRestore(_ items: [StagedTrashItem]) {
        guard canOpenStagedActions, let plan = BatchRestorePlan(items: items),
              let review = StagedTrashReview(items: plan.items) else { return }
        guard matchesSavedReceipts(review), stagedInventory.recheck(items) else {
            showProblem(AppStrings.batchChanged); return
        }
        runRestoreTask(status: AppStrings.checkRestore) { [self] in
            do {
                try await service.preflightRestore(items)
                guard !isPresentingPrompt, matchesSavedReceipts(review), stagedInventory.recheck(items) else {
                    showProblem(AppStrings.batchChanged); return
                }
                batchReview = review
                statusMessage = AppStrings.batchTitle
            } catch { statusMessage = AppStrings.restoreStopped; showProblem(error.localizedDescription) }
        }
    }

    func confirmSessionRestore(_ review: StagedTrashReview) {
        guard !isWorking, batchReview?.id == review.id else { return }
        batchReview = nil
        guard stagedHistoryError == nil, matchesSavedReceipts(review), stagedInventory.recheck(review.items) else {
            showProblem(AppStrings.batchChanged); return
        }
        runRestoreTask(status: AppStrings.restoring) { [self] in
            storage.refresh()
            let before = freeBytes
            var confirmed: [StagedTrashItem] = [], problem: String?
            do {
                let result = try await service.restoreBatch(review.items)
                problem = result.failure
                for row in result.restored {
                    guard let item = review.items.first(where: { $0.path.utf8.elementsEqual(row.trashPath.utf8)
                        && $0.originalPath?.utf8.elementsEqual(row.restoredPath.utf8) == true }),
                          !confirmed.contains(item) else { problem = AppStrings.batchChanged; continue }
                    confirmed.append(item)
                }
                try forgetRestored(confirmed)
                if confirmed.count != review.items.count && problem == nil { problem = AppStrings.batchChanged }
            } catch { problem = error.localizedDescription }
            storage.refresh()
            journal.recordRestore(count: confirmed.count, unfinished: review.items.count - confirmed.count,
                                  before: before, after: freeBytes, partial: problem != nil)
            statusMessage = AppStrings.restoredCount(confirmed.count)
            if let problem { showProblem(statusMessage + "\n\n" + problem) }
        }
    }
}
