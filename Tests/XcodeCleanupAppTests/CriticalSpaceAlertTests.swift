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
        init() throws {
            defaults = try #require(UserDefaults(suiteName: domain))
            let rows: [[String: Any]] = [("local", 1, true), ("external", 2, true), ("busy", 1, false)].enumerated().map { index, row in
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
                                 plannerVolumeDevice: 1)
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
        #expect(review.scope == .spaceGoal(1_000_000_000) && review.candidates.map(\.id) == ["cache:local"])
        #expect(m.selectedIDs == ["cache:external"] && !m.pendingCriticalReview)
        m.openCriticalSpaceAlert()
        #expect(!m.pendingCriticalReview)
        #expect(!m.applyReviewedSelection(review, allowIrreversible: true))
        f.sample.free = 1_000_000_000
        #expect(!m.applyReviewedSelection(review, allowIrreversible: false))
        #expect(await f.service.appliedIDs.isEmpty)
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
