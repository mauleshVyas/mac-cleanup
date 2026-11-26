//
//  CleanupRunReportTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//
import Foundation
import Testing
@testable import XcodeCleanupApp
@testable import XcodeCleanupCore

struct CleanupRunReportTests {
    @Test func missingCapacityDoesNotHideAConfirmedMove() throws {
        let data = Data(#"{"applied_at":"fixture","results":[{"id":"receipt","result":"moved-to-trash","path":"/fixture/Trash/receipt"}],"free_bytes_before":0,"free_bytes_after":null,"immediate_reclaimed_bytes":null,"note":"fixture"}"#.utf8)
        let result = try JSONDecoder().decode(ApplyResult.self, from: data)
        #expect(result.freeBytesBefore == 0 && result.freeBytesAfter == nil && result.immediateReclaimedBytes == nil)
        let report = CleanupRunReport(result: result, approved: [], warnings: [])
        #expect(report.moved.map(\.id) == ["receipt"])
        #expect(report.movedBytesAtScan == nil && report.freeBefore == 0 && report.freeAfter == nil)
    }

    @Test func unknownReadingsNeverReportAGainOrLoss() {
        #expect(AppStrings.freeSpaceChange(before: nil, after: 1024) == AppStrings.unavailableChange)
        #expect(AppStrings.freeSpaceChange(before: 1024, after: nil) == AppStrings.unavailableChange)
    }

    @Test func aSmallMeasuredChangeIsNotRoundedToZero() {
        #expect(AppStrings.freeSpaceChange(before: 0, after: 0) == AppStrings.unchangedSize)
        #expect(AppStrings.freeSpaceChange(before: 0, after: 512) == "+" + StorageFormat.preciseBytes(512))
        #expect(AppStrings.freeSpaceChange(before: 512, after: 0) == "−" + StorageFormat.preciseBytes(512))
    }

    @Test func mixedResultsNeverCountSkippedItemsAsDeleted() throws {
        let result = try JSONDecoder().decode(ApplyResult.self, from: Data(#"{"applied_at":"fixture","results":[{"id":"moved","result":"moved-to-trash","path":"/private/tmp/trash/moved"},{"id":"simulator","result":"deleted-by-simctl"}],"free_bytes_before":100,"free_bytes_after":100,"immediate_reclaimed_bytes":0,"note":"fixture","skipped":[{"id":"busy","label":"Busy logs","path":"/private/tmp/busy","reason":"In use"}],"not_attempted_ids":["pending"],"failure":"Identity changed."}"#.utf8))
        let candidates = try ["moved", "simulator", "busy", "pending"].map { id in
            try JSONDecoder().decode(CleanupCandidate.self, from: Data("""
            {"id":"\(id)","category":"fixture","label":"\(id)","path":"/private/tmp/\(id)","bytes":256,"risk":"regenerable","action":"trash-path","reason":"fixture","evidence":[],"regeneration_cost":"fixture"}
            """.utf8))
        }
        let report = CleanupRunReport(result: result, approved: candidates, warnings: ["Receipt warning"])
        #expect(report.moved.map(\.id) == ["moved"])
        #expect(report.movedBytesAtScan == 256 && report.freeBefore == report.freeAfter)
        #expect(CleanupRunReport(result: result, approved: candidates + candidates, warnings: []).movedBytesAtScan == nil)
        #expect(report.deleted.map(\.id) == ["simulator"])
        #expect(report.skipped.map(\.id) == ["busy"])
        #expect(report.unfinished.map(\.id) == ["pending"])
        #expect(report.problems == ["Identity changed.", "Receipt warning"])
        #expect(report.noMovesMessage == nil)
        #expect(report.summary == AppStrings.cleanupResultCounts(moved: 1, deleted: 1, skipped: 1, unfinished: 1))
    }

    @Test func unverifiedFailureNeverClaimsNothingChanged() throws {
        let result = try JSONDecoder().decode(ApplyResult.self, from: Data(#"{"applied_at":"fixture","results":[],"free_bytes_before":100,"free_bytes_after":100,"immediate_reclaimed_bytes":0,"note":"fixture","failure":"Cannot verify file usage."}"#.utf8))
        #expect(result.skippedItems.isEmpty)
        let report = CleanupRunReport(result: result, approved: [], warnings: [])
        #expect(report.title == AppStrings.cleanupStoppedTitle)
        #expect(report.noMovesMessage == AppStrings.cleanupNoConfirmedMoves)
    }

    @Test func alreadyMissingAndUnfinishedPathsNeverCountAsPermanentDeletions() {
        let reviewed = ["gone", "missing", "pending"].map { name in
            StagedTrashItem(candidateID: name, label: name, path: "/fixture/" + name,
                            logicalBytes: 300, device: 1, inode: 2, owner: nil,
                            modifiedNanoseconds: nil, stagedAt: .distantPast)
        }
        let result = PermanentDeleteResult(deletedPaths: [reviewed[0].path], missingPaths: [reviewed[1].path],
                                           logicalBytes: 300, freeBytesBefore: 800, freeBytesAfter: 600, failure: "Stopped")
        let report = CleanupRunReport(deletion: result, reviewed: reviewed, warnings: ["Save failed"])
        #expect(report.deleted.map(\.label) == ["gone"])
        #expect(report.absent.map(\.label) == ["missing"])
        #expect(report.unfinished.map(\.label) == ["pending"])
        #expect(report.problems == ["Stopped", "Save failed"])
        #expect(report.movedBytesAtScan == nil && report.moved.isEmpty && report.skipped.isEmpty)
        #expect(report.freeBefore == 800 && report.freeAfter == 600)
        #expect(report.title == AppStrings.cleanupStoppedTitle)
    }
}
