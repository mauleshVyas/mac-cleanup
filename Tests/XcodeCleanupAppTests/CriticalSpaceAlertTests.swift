//  CriticalSpaceAlertTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 27/11/2026.

import Foundation
import Testing
import UserNotifications
@testable import XcodeCleanupApp
@testable import XcodeCleanupCore

private actor CriticalCapture: StorageNotificationDelivery {
    private(set) var messages: [String] = []
    var authorized = true
    func isAuthorized() -> Bool { authorized }
    func setAuthorized(_ value: Bool) { authorized = value }
    func send(id: String, title: String, body: String, route: StorageAlertRoute?) throws {
        guard case .criticalSpace = route else { return }
        let content = UNMutableNotificationContent()
        route?.attach(to: content)
        guard CriticalSpaceRoute(content: content, action: CriticalSpaceRoute.action) != nil else { throw CocoaError(.validationMissingMandatoryProperty) }
        messages.append(body)
    }
}

@MainActor
struct CriticalSpaceAlertTests {
    private final class Sample {
        var free: UInt64? = 999_999_000
        var total: UInt64? = 100_000_000_000
    }

    @MainActor private struct Fixture {
        let domain = "critical-fixture-" + UUID().uuidString
        let model: CleanupModel, service: FakeCleanup, defaults: UserDefaults
        let sample = Sample(), alerts = CriticalCapture()
        init(secondLocal: Bool = false) throws {
            defaults = try #require(UserDefaults(suiteName: domain))
            let inputs = [("local", 1, true), ("external", 2, true), ("busy", 1, false)] + (secondLocal ? [("second", 1, true)] : [])
            let rows: [[String: Any]] = inputs.enumerated().map { index, row in
                ["id": "cache:" + row.0, "label": row.0, "category": "Caches", "path": "/fixture/" + row.0,
                 "bytes": 4096, "risk": row.2 ? "regenerable" : "preserve", "action": row.2 ? "trash-path" : "report-only",
                 "evidence": [], "reason": "fixture", "regeneration_cost": "fixture",
                 "fingerprint": ["device": row.1, "inode": index + 1, "uid": 501, "modified_ns": 1, "bytes": 4096]]
            }
            service = try FakeCleanup(auditData: JSONSerialization.data(withJSONObject: [
                "schema_version": 2, "created_at": "fixture", "host": "fixture", "home": "/fixture", "applications": "/fixture/Applications",
                "candidate_bytes": 12288, "actionable_bytes": 8192, "bytes_by_risk": [:], "candidates": rows
            ]))
            let reading = sample
            model = CleanupModel(defaults: defaults, service: service, notificationDelivery: alerts, loadPersistedData: false,
                                 startMonitoring: false, storage: MenuBarStorage(capacityReader: { (reading.free, reading.total) }),
                                 plannerVolumeDevice: 1, inspectStaged: { _ in .present })
            model.preferences.notificationsEnabled = true
        }
        func close() { defaults.removePersistentDomain(forName: domain) }
    }

    @Test func defaultClickAndNamedActionNavigateButDismissAndPayloadCannot() {
        let content = UNMutableNotificationContent()
        StorageAlertRoute.criticalSpace.attach(to: content)
        #expect(content.userInfo.isEmpty)
        #expect(CriticalSpaceRoute(content: content, action: UNNotificationDefaultActionIdentifier) != nil)
        #expect(CriticalSpaceRoute(content: content, action: CriticalSpaceRoute.action) != nil)
        #expect(CriticalSpaceRoute(content: content, action: UNNotificationDismissActionIdentifier) == nil)
        #expect(CriticalSpaceRoute(content: content, action: BudgetAlertRoute.reviewAction) == nil)
        content.userInfo = ["path": "/must-not-be-used"]
        #expect(CriticalSpaceRoute(content: content, action: CriticalSpaceRoute.action) == nil)
    }

    @Test func bannerIsPromptWithoutScanAndNamesOnlyFreshSameVolumeCandidate() async throws {
        let f = try Fixture(); defer { f.close() }
        await f.alerts.setAuthorized(false)
        await f.model.sendStorageNotifications()
        #expect(await f.alerts.messages.isEmpty)
        await f.alerts.setAuthorized(true)
        await f.model.sendStorageNotifications()
        #expect(await f.alerts.messages == [AppStrings.criticalScanPrompt])
        f.sample.free = 1_000_000_000
        f.model.storage.refresh()
        f.sample.free = 999_999_000
        f.model.storage.refresh()
        f.model.scan()
        await f.model.scanTask?.value
        let messages = await f.alerts.messages
        #expect(messages.count == 2 && messages.last?.contains("local") == true)
        #expect(messages.last?.contains("external") == false && messages.last?.contains("/fixture/") == false)
        f.model.scanCompletedAt = .distantPast
        #expect(f.model.criticalBannerBody() == AppStrings.criticalScanPrompt)
        await f.model.sendStorageNotifications()
        #expect(await f.alerts.messages.count == 2)
    }

    @Test func deferredClickOpensOnlySafeLocalReviewWithoutTakingOverManualSelection() async throws {
        let f = try Fixture(); defer { f.close() }
        let m = f.model
        m.scan()
        await m.scanTask?.value
        m.selectedIDs = ["cache:external"]
        m.presentSelectedReview()
        let original = try #require(m.presentedReview)
        m.openCriticalSpaceAlert()
        #expect(m.presentedReview?.id == original.id && m.pendingCriticalReview)
        m.presentedReview = nil
        m.resumeCriticalSpaceAlert()
        let review = try #require(m.presentedReview)
        #expect(review.scope == .criticalSpace && review.candidates.map(\.id) == ["cache:local"])
        #expect(m.selectedIDs == ["cache:external"] && !m.pendingCriticalReview)
        m.openCriticalSpaceAlert()
        #expect(!m.pendingCriticalReview)
        #expect(!m.applyReviewedSelection(review, checkedIDs: Set(review.candidates.map(\.id)), allowIrreversible: true))
        f.sample.free = 1_000_000_000
        #expect(!m.applyCriticalSelection(review, checkedIDs: ["cache:local"], permanently: true))
        #expect(await f.service.appliedIDs.isEmpty)
    }

    @Test(arguments: ["empty", "extra", "outside-volume", "different-review", "expired", "plan-changed", "unchecked-entrypoint"])
    func invalidSelectionsCannotStartAMove(_ condition: String) async throws {
        let f = try Fixture(secondLocal: true); defer { f.close() }
        f.sample.free = 999_000_000
        let model = f.model
        model.openCriticalSpaceAlert()
        await model.scanTask?.value
        let review = try #require(model.presentedReview)
        #expect(review.candidates.count == 2)
        var ids: Set<String> = ["cache:second"]
        var submitted = review
        switch condition {
        case "empty": ids = []
        case "extra": ids.insert("cache:busy")
        case "outside-volume": ids = ["cache:external"]
        case "different-review": submitted = try #require(review.checkedItems(ids, requestPermanentReview: true))
        case "expired": model.scanCompletedAt = .distantPast
        case "plan-changed": f.sample.free = 999_999_900
        default: break
        }
        if condition == "unchecked-entrypoint" {
            #expect(!model.applyReviewedSelection(review, checkedIDs: Set(review.candidates.map(\.id)), allowIrreversible: false))
        } else {
            #expect(!model.applyCriticalSelection(submitted, checkedIDs: ids, permanently: true))
        }
        #expect(await f.service.appliedIDs.isEmpty)
        #expect(model.presentedStagedReview == nil && model.presentedReview?.id == review.id)
    }

    @Test(arguments: ["permanent", "trash", "partial", "reused-path", "missing", "wrong-inode"])
    func permanentReviewContainsOnlyNewVerifiedCheckedReceipts(_ mode: String) async throws {
        let f = try Fixture(secondLocal: true); defer { f.close() }
        f.sample.free = 999_000_000
        let model = f.model
        model.openCriticalSpaceAlert()
        await model.scanTask?.value
        let review = try #require(model.presentedReview)
        let oldPath = "/fixture/Trash/older"
        let old = StagedTrashItem(candidateID: "old", label: "Old", path: oldPath, logicalBytes: 1, device: 1,
                                  inode: 9, owner: 501, modifiedNanoseconds: 1, stagedAt: .now)
        model.stagedItems = [old]
        model.selectedStagedIDs = [old.id]
        model.selectedIDs = ["cache:local"]
        let item = StagedTrashItem(candidateID: "cache:second", label: "Second", path: mode == "reused-path" ? oldPath : "/fixture/Trash/new",
                                   logicalBytes: 4096, device: 1, inode: mode == "wrong-inode" ? 5 : 4, owner: 501,
                                   modifiedNanoseconds: 1, stagedAt: .now, originalPath: "/fixture/second")
        var payload: [String: Any] = ["applied_at": "fixture", "note": "fixture",
            "results": [["id": item.candidateID, "result": "moved-to-trash", "path": item.path]]]
        if mode == "partial" { payload["failure"] = "fixture" }
        let result = try JSONDecoder().decode(ApplyResult.self, from: JSONSerialization.data(withJSONObject: payload))
        await f.service.setOutcome(.init(result: result, stagedItems: mode == "missing" ? [] : [item], trackingWarning: nil))
        #expect(model.applyCriticalSelection(review, checkedIDs: [item.candidateID], permanently: mode != "trash"))
        await model.cleanupTask?.value
        #expect(await f.service.appliedIDs == [[item.candidateID]] && model.destination == .overview)
        #expect(model.selectedIDs == ["cache:local"] && model.selectedStagedIDs == [old.id])
        if mode == "permanent" {
            let final = try #require(model.presentedStagedReview)
            #expect(final.items == [item] && model.presentedCleanupReport == nil)
            model.presentedStagedReview = nil
            #expect(!model.deleteStagedPermanently(final, checkedIDs: Set(final.items.map(\.id))) && model.stagedItems.contains(old) && model.stagedItems.contains(item))
        } else {
            #expect(model.presentedStagedReview == nil && model.presentedCleanupReport != nil)
        }
        await model.scanTask?.value
    }

    @Test func staleClickRescansAndDoesNotOfferExcludedOrUnverifiedFiles() async throws {
        let f = try Fixture(); defer { f.close() }
        let m = f.model
        m.preferences.excludedPaths = ["/fixture/local"]
        m.openCriticalSpaceAlert()
        await m.scanTask?.value
        #expect(await f.service.fullScans == 1 && m.presentedReview == nil)
        #expect(m.criticalReviewNotice == AppStrings.criticalNoItems)
        f.sample.free = nil
        m.openCriticalSpaceAlert()
        #expect(m.criticalReviewNotice == AppStrings.criticalUnknownCapacity)
        f.sample.free = 1_000_000_000
        m.openCriticalSpaceAlert()
        #expect(m.criticalReviewNotice == AppStrings.criticalRecovered)
        #expect(await f.service.fullScans == 1 && f.model.presentedReview == nil)
        #expect(await f.service.appliedIDs.isEmpty)
    }
}
