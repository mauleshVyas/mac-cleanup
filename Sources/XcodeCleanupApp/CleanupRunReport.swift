//
//  CleanupRunReport.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//
import Foundation
import XcodeCleanupCore

/// Display-only receipt. It deliberately contains no retry or mutation authority.
struct CleanupRunReport: Identifiable {
    struct Row: Identifiable {
        let id: String
        let label: String
        let path: String?
        let detail: String?
    }

    let id = UUID()
    let moved: [Row]
    let deleted: [Row]
    let skipped: [Row]
    let unfinished: [Row]
    let problems: [String]

    init(result: ApplyResult, approved: [CleanupCandidate], warnings: [String]) {
        let candidates = Dictionary(approved.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        moved = result.results.filter { $0.result == "moved-to-trash" }.map {
            Row(id: $0.id, label: candidates[$0.id]?.label ?? $0.id, path: $0.path, detail: nil)
        }
        deleted = result.results.filter { ["deleted-by-simctl", "runtime-deleted-by-simctl"].contains($0.result) }.map {
            Row(id: $0.id, label: candidates[$0.id]?.label ?? $0.id, path: nil, detail: nil)
        }
        skipped = result.skippedItems.map { Row(id: $0.id, label: $0.label, path: $0.path, detail: $0.reason) }
        let accounted = Set(moved.map(\.id) + deleted.map(\.id) + skipped.map(\.id))
        // Also support older partial receipts without not_attempted_ids.
        unfinished = approved.filter { !accounted.contains($0.id) }.map {
            Row(id: $0.id, label: $0.label, path: $0.path, detail: AppStrings.cleanupNotCompletedDetail)
        }
        problems = [result.failure].compactMap { $0 } + warnings
    }

    var title: String {
        if !problems.isEmpty || !unfinished.isEmpty { return AppStrings.cleanupStoppedTitle }
        return skipped.isEmpty ? AppStrings.cleanupFinishedTitle : AppStrings.cleanupSkippedTitle
    }
    var summary: String {
        AppStrings.cleanupResultCounts(moved: moved.count, deleted: deleted.count,
                                       skipped: skipped.count, unfinished: unfinished.count)
    }
    var noMovesMessage: String? {
        guard moved.isEmpty && deleted.isEmpty else { return nil }
        return problems.isEmpty && unfinished.isEmpty ? AppStrings.cleanupNothingMoved : AppStrings.cleanupNoConfirmedMoves
    }
}
