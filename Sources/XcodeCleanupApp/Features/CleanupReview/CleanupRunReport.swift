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
    let absent: [Row]
    let unfinished: [Row]
    let problems: [String]
    let movedBytesAtScan: UInt64?
    let freeBefore: UInt64?
    let freeAfter: UInt64?

    init(result: ApplyResult, approved: [CleanupCandidate], warnings: [String]) {
        let candidates = Dictionary(approved.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        moved = result.results.filter { $0.result == "moved-to-trash" }.map {
            Row(id: $0.id, label: candidates[$0.id]?.label ?? $0.id, path: $0.path, detail: nil)
        }
        movedBytesAtScan = Self.sizeAtScan(of: moved, approved: approved)
        freeBefore = result.freeBytesBefore
        freeAfter = result.freeBytesAfter
        absent = []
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

    init(deletion: PermanentDeleteResult, reviewed: [StagedTrashItem], warnings: [String]) {
        let removed = Set(deletion.deletedPaths), missing = Set(deletion.missingPaths)
        func row(_ item: StagedTrashItem) -> Row {
            Row(id: item.path, label: item.label, path: item.path, detail: nil)
        }
        // A missing path is not a deletion. A partial failure leaves all other reviewed paths unconfirmed.
        deleted = reviewed.filter { removed.contains($0.path) }.map(row)
        absent = reviewed.filter { missing.contains($0.path) && !removed.contains($0.path) }.map(row)
        unfinished = reviewed.filter { !removed.contains($0.path) && !missing.contains($0.path) }.map(row)
        moved = []
        skipped = []
        movedBytesAtScan = nil
        freeBefore = deletion.freeBytesBefore
        freeAfter = deletion.freeBytesAfter
        problems = [deletion.failure].compactMap { $0 } + warnings
    }

    private static func sizeAtScan(of moves: [Row], approved: [CleanupCandidate]) -> UInt64? {
        guard !moves.isEmpty else { return nil }
        let candidates = Dictionary(grouping: approved, by: \.id)
        var seen = Set<String>()
        var total: UInt64 = 0
        for move in moves {
            guard seen.insert(move.id).inserted, let matches = candidates[move.id],
                  matches.count == 1, let candidate = matches.first else { return nil }
            let sum = total.addingReportingOverflow(candidate.bytes)
            guard !sum.overflow else { return nil }
            total = sum.partialValue
        }
        return total
    }

    var title: String {
        if !problems.isEmpty || !unfinished.isEmpty { return AppStrings.cleanupStoppedTitle }
        return skipped.isEmpty ? AppStrings.cleanupFinishedTitle : AppStrings.cleanupSkippedTitle
    }
    var summary: String {
        AppStrings.cleanupResultCounts(moved: moved.count, deleted: deleted.count,
                                       skipped: skipped.count, unfinished: unfinished.count, absent: absent.count)
    }
    var noMovesMessage: String? {
        guard moved.isEmpty && deleted.isEmpty else { return nil }
        return problems.isEmpty && unfinished.isEmpty ? AppStrings.cleanupNothingMoved : AppStrings.cleanupNoConfirmedMoves
    }
}
