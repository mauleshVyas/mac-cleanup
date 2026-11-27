//  Created by Maulesh Vyas on 26/11/2026.
import Testing
import UserNotifications
@testable import XcodeCleanupApp
@testable import XcodeCleanupCore

private actor WatchDelivery: StorageNotificationDelivery {
    private(set) var sent: [UUID] = []
    private var authorized = false
    func permit() { authorized = true }
    func isAuthorized() async -> Bool { authorized }
    func sendReadyReview(_ id: UUID) async throws { sent.append(id) }
    func send(id: String, title: String, body: String, route: StorageAlertRoute?) async throws {}
}

@MainActor struct ReadyReviewTests {
    @Test func onlyTypedBusyReceiptsOfferAWatchedItem() throws {
        let suite = UUID().uuidString, defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ReadyReviewWatches(defaults: defaults)
        let service = try FakeCleanup()
        let payload = service.session.payload, row = try #require(payload.candidates.first)
        for kind in ["busy", "unknown", ""] {
            let result = try receipt(row, kind: kind)
            let report = CleanupRunReport(result: result, approved: [row], warnings: [])
            store.prepare(report: report, approved: [row], result: result, payload: payload, policy: CleanupPreferences())
            #expect((store.offer(for: row.id, report: report.id) != nil) == (kind == "busy"))
            #expect(store.offer(for: row.id, report: UUID()) == nil)
        }
    }

    @Test func optedInIdleAlertRevalidatesOnOpenAndNeverApplies() async throws {
        let suite = UUID().uuidString, defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fake = try FakeCleanup(), delivery = WatchDelivery()
        func makeModel() -> CleanupModel {
            CleanupModel(defaults: defaults, service: fake, notificationDelivery: delivery,
                         loadPersistedData: false, startMonitoring: false, storage: MenuBarStorage(capacityReader: { (10, 20) }))
        }
        let model = makeModel()
        model.preferences.notificationsEnabled = true
        model.preferences.scheduledChecksEnabled = true
        model.preferences.quietHoursEnabled = false
        let payload = fake.session.payload, row = try #require(payload.candidates.first)
        let result = try receipt(row, kind: "busy")
        let report = CleanupRunReport(result: result, approved: [row], warnings: [])
        model.readyWatches.prepare(report: report, approved: [row], result: result, payload: payload, policy: model.preferences)
        model.readyWatches.add(row.id, report: report.id)
        model.readyWatches.add(row.id, report: report.id)
        let id = try #require(model.readyWatches.entries.first?.id)
        #expect(model.readyWatches.entries.count == 1)
        model.runScan(forQuickCleanup: false, scheduled: true); await model.scanTask?.value
        #expect(await delivery.sent.isEmpty)
        await delivery.permit()
        model.scan(); await model.scanTask?.value
        #expect(await delivery.sent.isEmpty)
        for _ in 0..<2 {
            model.runScan(forQuickCleanup: false, scheduled: true); await model.scanTask?.value
        }
        #expect(await delivery.sent == [id])
        let reopened = makeModel()
        reopened.presentedCleanupReport = report
        reopened.openReadyReview(.init(id: id))
        #expect(reopened.scanTask == nil && reopened.pendingReadyRoute?.id == id)
        reopened.presentedCleanupReport = nil
        reopened.resumeReadyReview()
        await reopened.scanTask?.value
        #expect(reopened.presentedReview?.candidates == [row])
        #expect(reopened.presentedReview?.scope == .row && reopened.selectedIDs.isEmpty)
        reopened.presentedReview = nil
        reopened.preferences.excludedPaths = ["/private/tmp"]
        reopened.openReadyReview(.init(id: id)); await reopened.scanTask?.value
        #expect(reopened.presentedReview == nil)
        reopened.readyWatches.remove(id)
        let cancelled = makeModel()
        cancelled.openReadyReview(.init(id: id))
        #expect(cancelled.scanTask == nil && cancelled.presentedReview == nil)
        #expect(await fake.appliedIDs.isEmpty)
    }

    @Test func notificationRouteCannotSupplyPathsOrHandleDismissal() throws {
        let route = ReadyReviewRoute(id: UUID()), content = UNMutableNotificationContent()
        route.attach(to: content)
        #expect(content.userInfo.count == 1)
        #expect(ReadyReviewRoute(content: content, action: ReadyReviewRoute.action) == route)
        #expect(ReadyReviewRoute(content: content, action: UNNotificationDefaultActionIdentifier) == route)
        #expect(ReadyReviewRoute(content: content, action: UNNotificationDismissActionIdentifier) == nil)
        content.userInfo = ["watch": "/private/tmp/file"]
        #expect(ReadyReviewRoute(content: content, action: ReadyReviewRoute.action) == nil)
    }

    private func receipt(_ row: CleanupCandidate, kind: String) throws -> ApplyResult {
        let json: [String: Any] = ["applied_at": "fixture", "note": "", "results": [],
            "skipped": [["id": row.id, "kind": kind, "path": row.path ?? "", "label": row.label, "reason": "busy"]]]
        return try JSONDecoder().decode(ApplyResult.self, from: JSONSerialization.data(withJSONObject: json))
    }
}
