//
//  ContextualCleanupTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.
//
import Foundation
import Testing
@testable import XcodeCleanupApp
@testable import XcodeCleanupCore

@MainActor
struct ContextualCleanupTests {
    @MainActor private struct Fixture {
        let defaults: UserDefaults
        let domain = UUID().uuidString
        let service: FakeCleanup
        let model: CleanupModel
        init(useCacheIDs: Bool = false, capacity: @escaping () -> (UInt64?, UInt64?) = { (100, 1000) }) async throws {
            defaults = try #require(UserDefaults(suiteName: domain))
            let inputs = [("a", "trash-path", "regenerable"), ("b", "trash-path", "regenerable"),
                          ("sim", "simctl-delete-device", "destructive"), ("protected", "report-only", "preserve")]
            let rows: [[String: Any]] = inputs.enumerated().map { index, input in
                ["id": useCacheIDs && input.2 == "regenerable" ? "cache:" + input.0 : input.0,
                 "category": "cache", "label": input.0, "path": "/fixture/" + input.0,
                 "action": input.1, "risk": input.2, "reason": "fixture", "regeneration_cost": "fixture", "evidence": [],
                 "bytes": 7, "fingerprint": ["device": 1, "inode": index + 1, "uid": 501, "modified_ns": 42, "bytes": 7]]
            }
            service = try FakeCleanup(auditData: JSONSerialization.data(withJSONObject: [
                "schema_version": 2, "created_at": "fixture", "home": "/fixture", "host": "fixture", "applications": "/Apps",
                "candidate_bytes": 28, "actionable_bytes": 21, "bytes_by_risk": [:], "candidates": rows
            ]))
            model = CleanupModel(defaults: defaults, service: service, loadPersistedData: false, startMonitoring: false,
                                 storage: MenuBarStorage(capacityReader: capacity), plannerVolumeDevice: 1, inspectStaged: { _ in .present })
            model.scan()
            await model.scanTask?.value
        }
        func close() { defaults.removePersistentDomain(forName: domain) }
        func item(_ id: String) throws -> CleanupCandidate { try #require(model.candidates.first { $0.id == id }) }
        func receipt(_ id: String, inode: UInt64 = 1) -> StagedTrashItem {
            StagedTrashItem(candidateID: id, label: id, path: "/fixture/Trash/" + id, logicalBytes: 7, device: 1,
                           inode: inode, owner: 501, modifiedNanoseconds: 42, stagedAt: .now, originalPath: "/fixture/" + id,
                           cleanupSessionID: "fixture")
        }
    }

    @Test func rowOrGroupReviewMatchesTheClickedRowWithoutEditingTheSelection() async throws {
        let f = try await Fixture(); defer { f.close() }
        let model = f.model
        model.selectedIDs = ["a", "b"]
        model.presentCandidateAction(on: try f.item("a"))
        let group = try #require(model.presentedReview)
        #expect(group.candidates.map(\.id) == ["a", "b"])
        model.selectedIDs.remove("a")
        #expect(!model.isCurrent(group))
        model.presentedReview = nil
        model.presentCandidateAction(on: try f.item("a"))
        let row = try #require(model.presentedReview)
        #expect(row.candidates.map(\.id) == ["a"] && model.isCurrent(row))
        model.presentedReview = nil
        #expect(model.selectedIDs == ["b"])
        model.presentCandidateAction(on: try f.item("protected"))
        #expect(model.presentedReview == nil)
        model.selectedIDs = ["a", "sim"]
        model.presentCandidateAction(permanently: true)
        #expect(model.presentedReview == nil)
        model.presentCandidateAction(on: try f.item("sim"))
        let mixed = try #require(model.presentedReview)
        #expect(mixed.approvedIDs(auditURL: mixed.auditURL, candidates: mixed.candidates, allowIrreversible: false) == nil)
        #expect(await f.service.appliedIDs.isEmpty)
    }

    @Test func meetingSpaceGoalAfterReviewCannotMoveThePreviousPlan() async throws {
        var free: UInt64 = 100
        let f = try await Fixture(useCacheIDs: true, capacity: { (free, 1000) }); defer { f.close() }
        f.model.selectedIDs = ["sim"]
        let plan = f.model.freeSpacePlan(target: 106)
        try #require(plan.suggested.count == 1)
        f.model.reviewSpacePlan(target: 106, shown: plan.suggested)
        let review = try #require(f.model.presentedReview)
        #expect(review.scope == .spaceGoal(106) && review.candidates == plan.suggested)
        free = 107
        #expect(!f.model.applyReviewedSelection(review, checkedIDs: Set(review.candidates.map(\.id)), allowIrreversible: false))
        #expect(!f.model.isCurrent(review) && f.model.selectedIDs == ["sim"])
        #expect(await f.service.appliedIDs.isEmpty)
    }

    @Test(arguments: ["quick", "manual", "mixed-keep-simulator", "mixed-only-simulator", "permanent"])
    func onlyExplicitlyCheckedRowsReachTheOriginalOperation(_ mode: String) async throws {
        let f = try await Fixture(); defer { f.close() }
        let model = f.model
        let mixed = mode.hasPrefix("mixed")
        model.selectedIDs = mixed ? ["a", "b", "sim"] : ["a", "b"]
        if mode == "quick" { model.requestQuickCleanup() }
        else { model.presentCandidateAction(permanently: mode == "permanent") }
        let shown = try #require(model.presentedReview)
        let sim = mode == "mixed-only-simulator"
        let target = sim ? "sim" : "b"
        #expect(!model.applyReviewedSelection(shown, checkedIDs: [], allowIrreversible: false))
        #expect(!model.applyReviewedSelection(shown, checkedIDs: [target, "protected"], allowIrreversible: sim))
        #expect(!model.applyReviewedSelection(shown, checkedIDs: [target], allowIrreversible: !sim))
        #expect(await f.service.appliedIDs.isEmpty)
        let receipt = f.receipt(target, inode: 2)
        let result = try JSONDecoder().decode(ApplyResult.self, from: JSONSerialization.data(withJSONObject: [
            "applied_at": "fixture", "note": "fixture",
            "results": [["id": target, "result": sim ? "deleted" : "moved-to-trash", "path": receipt.path]]
        ]))
        await f.service.setOutcome(.init(result: result, stagedItems: sim ? [] : [receipt], trackingWarning: nil))
        try #require(model.applyReviewedSelection(shown, checkedIDs: [target], allowIrreversible: sim))
        await model.cleanupTask?.value
        #expect(await f.service.appliedIDs == [[target]])
        #expect(model.selectedIDs.contains("a") && !model.selectedIDs.contains(target))
        if mode == "permanent" { #expect(model.presentedStagedReview?.items == [receipt]) }
        else { #expect(model.presentedStagedReview == nil) }
        await model.scanTask?.value
    }

    @Test(arguments: [true, false])
    func rescanAfterFailureRequiresFreshAuditAndCannotRetryBusyOrUnrelatedItems(fresh: Bool) async throws {
        let f = try await Fixture(); defer { f.close() }
        let model = f.model
        model.selectedIDs = ["a", "b"]
        model.presentSelectedReview()
        let original = try #require(model.presentedReview)
        let result = try JSONDecoder().decode(ApplyResult.self, from: Data(#"{"applied_at":"fixture","results":[],"skipped":[{"id":"b","label":"b","reason":"Busy"}],"failure":"Stopped","not_attempted_ids":["a"],"note":"fixture"}"#.utf8))
        await f.service.setOutcome(.init(result: result, stagedItems: [], trackingWarning: nil))
        try #require(model.applyReviewedSelection(original, checkedIDs: Set(original.candidates.map(\.id)), allowIrreversible: false))
        await model.cleanupTask?.value
        let report = try #require(model.presentedCleanupReport)
        try #require(model.canReviewUnfinished(report))
        model.selectedIDs = ["sim"]
        let prior = try #require(model.auditSession)
        if fresh {
            let next = prior.directoryURL.appendingPathComponent("fresh")
            await f.service.replaceSession(.init(payload: prior.payload, directoryURL: next, auditURL: next.appendingPathComponent("audit.json"),
                                                 reportURL: next.appendingPathComponent("report.md"), freeBytes: 9, totalBytes: 10))
        }
        model.rescanForUnfinished(report)
        await model.scanTask?.value
        #expect(await f.service.appliedIDs.count == 1)
        #expect(!model.applyReviewedSelection(original, checkedIDs: Set(original.candidates.map(\.id)), allowIrreversible: false))
        if fresh {
            let review = try #require(model.presentedReview)
            #expect(review.scope == .recovered(previousCount: 2) && review.candidates.map(\.id) == ["a"])
            #expect(model.isCurrent(review) && !review.requestsPermanentReview)
            #expect(!model.applyReviewedSelection(review, checkedIDs: Set(review.candidates.map(\.id)), allowIrreversible: true))
            model.presentedReview = nil // Cancel.
            #expect(!model.applyReviewedSelection(review, checkedIDs: Set(review.candidates.map(\.id)), allowIrreversible: false))
        } else {
            #expect(model.presentedReview == nil && model.statusMessage == AppStrings.recoveryUnavailable)
        }
        #expect(await f.service.appliedIDs.count == 1)
    }

    @Test(arguments: [false, true])
    func completedMoveRefreshesBehindReceiptAndUsesNewInventory(recreated: Bool) async throws {
        let f = try await Fixture(); defer { f.close() }
        let model = f.model, prior = try #require(model.auditSession)
        model.selectedIDs = ["b"] // An unrelated checked row should survive only if it still matches.
        model.presentCandidateAction(on: try f.item("a"))
        let review = try #require(model.presentedReview), receipt = f.receipt("a")
        let result = try JSONDecoder().decode(ApplyResult.self, from: Data(#"{"applied_at":"fixture","note":"","results":[{"id":"a","result":"moved-to-trash","path":"/fixture/Trash/a"}],"failure":"Later item changed."}"#.utf8))
        await f.service.setOutcome(.init(result: result, stagedItems: [receipt], trackingWarning: nil))
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(prior.payload)) as? [String: Any])
        var rows = try #require(json["candidates"] as? [[String: Any]])
        if recreated {
            var fp = try #require(rows[0]["fingerprint"] as? [String: Any]); fp["inode"] = 10
            rows[0]["fingerprint"] = fp
        } else { rows.removeFirst() }
        json["candidates"] = rows
        let payload = try JSONDecoder().decode(AuditPayload.self, from: JSONSerialization.data(withJSONObject: json))
        let next = prior.directoryURL.appendingPathComponent("next")
        await f.service.replaceSession(.init(payload: payload, directoryURL: next, auditURL: next.appendingPathComponent("audit.json"),
                                             reportURL: next.appendingPathComponent("report.md"), freeBytes: 10, totalBytes: 100))
        await f.service.delayNext()
        try #require(model.applyReviewedSelection(review, checkedIDs: Set(review.candidates.map(\.id)), allowIrreversible: false))
        await model.cleanupTask?.value
        let report = try #require(model.presentedCleanupReport)
        #expect(model.candidates.isEmpty && !model.isDiscoveryCurrent)
        let scan = try #require(model.scanTask)
        var started = f.service.started.makeAsyncIterator()
        _ = await started.next()
        #expect(report.moved.map(\.id) == ["a"] && model.stagedItems == [receipt])
        await f.service.complete()
        await scan.value
        #expect(model.isDiscoveryCurrent && model.presentedCleanupReport?.id == report.id)
        #expect(model.selectedIDs == ["b"] && model.candidates.contains { $0.id == "b" })
        #expect(model.candidates.first(where: { $0.id == "a" })?.fingerprint?.inode == (recreated ? 10 : nil))
        model.presentedCleanupReport = nil
        #expect(await f.service.fullScans == 2 && f.model.scanTask == nil)
        #expect(await f.service.appliedIDs == [["a"]])
    }

    @Test(arguments: ["complete", "normal-trash", "partial", "warning", "wrong-identity", "missing-receipt", "wrong-path"])
    func onlyFullyTrackedExplicitRequestsOpenTheSecondReview(_ scenario: String) async throws {
        let f = try await Fixture(); defer { f.close() }
        let model = f.model
        let old = f.receipt("older")
        model.stagedItems = [old]
        model.selectedStagedIDs = [old.id]
        model.selectedIDs = ["b"]
        let a = try f.item("a")
        model.presentCandidateAction(on: a, permanently: scenario != "normal-trash")
        let review = try #require(model.presentedReview)
        let receipt = f.receipt("a", inode: scenario == "wrong-identity" ? 99 : 1)
        var payload: [String: Any] = ["applied_at": "fixture", "note": "fixture",
            "results": [["id": "a", "result": "moved-to-trash", "path": scenario == "wrong-path" ? old.path : receipt.path]]]
        if scenario == "partial" { payload["failure"] = "partial fixture" }
        let result = try JSONDecoder().decode(ApplyResult.self, from: JSONSerialization.data(withJSONObject: payload))
        await f.service.setOutcome(ApplyOutcome(result: result, stagedItems: scenario == "missing-receipt" ? [] : [receipt],
                                                trackingWarning: scenario == "warning" ? "fixture" : nil))
        #expect(model.applyReviewedSelection(review, checkedIDs: Set(review.candidates.map(\.id)), allowIrreversible: false))
        await model.cleanupTask?.value
        #expect(await f.service.appliedIDs == [["a"]])
        #expect(model.selectedIDs == ["b"] && model.selectedStagedIDs == [old.id])
        if scenario == "complete" {
            let final = try #require(model.presentedStagedReview)
            #expect(final.items == [receipt])
            #expect(model.presentedCleanupReport == nil)
            #expect(model.scanTask == nil && model.candidates.isEmpty)
            model.presentedStagedReview = nil
            model.resumeCleanupRefresh()
            await model.scanTask?.value
            #expect(await f.service.fullScans == 2)
            #expect(model.stagedItems.contains(receipt) && model.stagedItems.contains(old))
            #expect(!model.deleteStagedPermanently(final, checkedIDs: Set(final.items.map(\.id))))
        } else {
            #expect(model.presentedStagedReview == nil && model.presentedCleanupReport != nil)
        }
    }
}
