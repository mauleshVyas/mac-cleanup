//  CleanupRetrySelection.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Foundation

/// Identity evidence for a fresh review after a partial failure. This is never apply authority.
public struct CleanupRetrySelection: Sendable {
    public let candidates: [CleanupCandidate]

    public init?(approved: [CleanupCandidate], result: ApplyResult) {
        guard let failure = result.failure, !failure.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let notAttempted = result.notAttemptedIDs, !notAttempted.isEmpty else { return nil }
        let reported = Set(result.results.map(\.id)).union(result.skippedItems.map(\.id))
        let unattempted = Dictionary(grouping: notAttempted, by: { $0 })
        let approvedIDs = Set(approved.map(\.id))
        guard reported.isSubset(of: approvedIDs), Set(unattempted.keys).isSubset(of: approvedIDs) else { return nil }
        let unique = Self.unambiguous(in: approved)
        let retained = approved.filter {
            unique[$0.id] != nil && unattempted[$0.id]?.count == 1 && !reported.contains($0.id)
                && Self.isEligible($0)
        }
        guard !retained.isEmpty else { return nil }
        candidates = retained
    }

    /// Returns current candidates in the order shown in the original review. A newly discovered
    /// item, even at an old path or with an old candidate ID, is never added to this selection.
    public func unchanged(in current: [CleanupCandidate]) -> [CleanupCandidate] {
        let unique = Self.unambiguous(in: current)
        return candidates.compactMap { previous in
            guard let fresh = unique[previous.id], Self.isEligible(fresh),
                  let path = fresh.path, let oldPath = previous.path, path.utf8.elementsEqual(oldPath.utf8),
                  fresh.fingerprint == previous.fingerprint, fresh.bytes == previous.bytes,
                  fresh.category == previous.category, fresh.action == previous.action, fresh.risk == previous.risk,
                  fresh.deviceSet == previous.deviceSet, fresh.identifier == previous.identifier else { return nil }
            return fresh
        }
    }

    private static func isEligible(_ item: CleanupCandidate) -> Bool {
        guard item.isRecommended, !item.id.isEmpty, !item.category.isEmpty, let path = item.path,
              path.utf8.first == 0x2f, !path.utf8.contains(0), let fingerprint = item.fingerprint,
              fingerprint.inode != 0, fingerprint.owner != nil else { return false }
        let parts = path.utf8.dropFirst().split(separator: 0x2f, omittingEmptySubsequences: false)
        return !parts.isEmpty && parts.allSatisfy {
            !$0.isEmpty && !$0.elementsEqual(".".utf8) && !$0.elementsEqual("..".utf8)
        }
    }

    /// Two audit IDs naming the same path are ambiguous even if just one ID appears eligible.
    private static func unambiguous(in items: [CleanupCandidate]) -> [String: CleanupCandidate] {
        let byID = Dictionary(grouping: items, by: \.id)
        let byPath = Dictionary(grouping: items, by: \.path)
        return byID.compactMapValues { group in
            guard group.count == 1, let item = group.first, let path = item.path,
                  byPath[path]?.count == 1 else { return nil }
            return item
        }
    }
}
