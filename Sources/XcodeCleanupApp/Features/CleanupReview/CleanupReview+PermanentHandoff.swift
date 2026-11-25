//
//  CleanupReview+PermanentHandoff.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.
//

import XcodeCleanupCore

extension CleanupReview {
    /// A completed move can open a new review, never approve deletion.
    func permanentHandoff(outcome: ApplyOutcome, warnings: [String]) -> StagedTrashReview? {
        let result = outcome.result
        guard requestsPermanentReview, warnings.isEmpty, outcome.trackingWarning == nil, result.failure == nil,
              result.skippedItems.isEmpty, result.notAttemptedIDs?.isEmpty != false,
              result.results.count == candidates.count, outcome.stagedItems.count == candidates.count else { return nil }
        let approved = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) })
        let moved = Dictionary(grouping: result.results, by: \.id)
        guard Set(outcome.stagedItems.map(\.candidateID)) == Set(approved.keys),
              outcome.stagedItems.allSatisfy({ item in
                  guard let source = approved[item.candidateID], let fp = source.fingerprint,
                        let rows = moved[item.candidateID], rows.count == 1, let row = rows.first else { return false }
                  return row.result == "moved-to-trash" && row.path == item.path && source.path == item.originalPath
                      && fp.device == item.device && fp.inode == item.inode && fp.modifiedNanoseconds == item.modifiedNanoseconds
                      && (fp.owner == nil || fp.owner == item.owner)
              }) else { return nil }
        return StagedTrashReview(items: outcome.stagedItems)
    }
}
