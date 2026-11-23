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
    @Test func mixedResultsNeverCountSkippedItemsAsDeleted() throws {
        let result = try JSONDecoder().decode(ApplyResult.self, from: Data(#"{"applied_at":"fixture","results":[{"id":"moved","result":"moved-to-trash","path":"/private/tmp/trash/moved"},{"id":"simulator","result":"deleted-by-simctl"}],"free_bytes_before":100,"free_bytes_after":100,"immediate_reclaimed_bytes":0,"note":"fixture","skipped":[{"id":"busy","label":"Busy logs","path":"/private/tmp/busy","reason":"In use"}],"not_attempted_ids":["pending"],"failure":"Identity changed."}"#.utf8))
        let candidates = try ["moved", "simulator", "busy", "pending"].map { id in
            try JSONDecoder().decode(CleanupCandidate.self, from: Data("""
            {"id":"\(id)","category":"fixture","label":"\(id)","path":"/private/tmp/\(id)","bytes":0,"risk":"regenerable","action":"trash-path","reason":"fixture","evidence":[],"regeneration_cost":"fixture"}
            """.utf8))
        }
        let report = CleanupRunReport(result: result, approved: candidates, warnings: ["Receipt warning"])
        #expect(report.moved.map(\.id) == ["moved"])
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
}
