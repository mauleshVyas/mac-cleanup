//  CleanupModel+Candidates.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import Foundation
import XcodeCleanupCore

extension CleanupModel {
    var canReviewCandidateActions: Bool {
        !isWorking && !isPresentingPrompt && isDiscoveryCurrent && stagedHistoryError == nil
    }

    var candidates: [CleanupCandidate] {
        (auditSession?.payload.candidates ?? []).filter { !preferences.excludes(path: $0.path) }
    }

    var destinationCandidates: [CleanupCandidate] { candidates(for: destination) }

    var filteredCandidates: [CleanupCandidate] {
        CandidateQuery.visible(destinationCandidates, filter: filter, searchText: searchText, sort: sort)
    }

    var selectedCandidates: [CleanupCandidate] {
        candidates.filter { selectedIDs.contains($0.id) && $0.isActionable }
    }

    var selectedBytes: UInt64 {
        selectedCandidates.reduce(0) { $0 + $1.bytes }
    }

    var selectableFilteredIDs: Set<String> {
        CleanupSelection.actionableIDs(in: filteredCandidates)
    }

    var recommendedFilteredIDs: Set<String> {
        Set(filteredCandidates.lazy.filter(\.isRecommended).map(\.id))
    }

    var hasUnselectedFilteredCandidates: Bool {
        !selectableFilteredIDs.subtracting(selectedIDs).isEmpty
    }

    var actionableBytes: UInt64 {
        auditSession?.payload.actionableBytes ?? 0
    }

    var recommendedBytes: UInt64 {
        CleanupNotificationPolicy.totalBytes(candidates.lazy.filter(\.isRecommended).map(\.bytes))
    }

    var reviewBytes: UInt64 {
        candidates.lazy.filter { $0.risk == .destructive }.reduce(0) { $0 + $1.bytes }
    }

    var protectedBytes: UInt64 {
        candidates.lazy.filter { $0.risk == .preserve }.reduce(0) { $0 + $1.bytes }
    }

    var topOpportunities: [CleanupCandidate] {
        Array(candidates.filter(\.isActionable).sorted { $0.bytes > $1.bytes }.prefix(5))
    }

    func candidates(for destination: CleanupDestination) -> [CleanupCandidate] {
        CandidateQuery.scope(candidates, to: destination)
    }

    func bytes(for destination: CleanupDestination) -> UInt64 {
        if destination == .staged {
            return StagedTrashReview(items: stagedItems.filter { stagedInventory.states[$0] == .present })?.bytes ?? 0
        }
        return candidates(for: destination).reduce(0) { $0 + $1.bytes }
    }
}
