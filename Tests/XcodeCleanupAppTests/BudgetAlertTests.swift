//
//  BudgetAlertTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.
//
import AppKit
import Testing
import UserNotifications
@testable import XcodeCleanupApp
@testable import XcodeCleanupCore

private actor CaptureAlerts: StorageNotificationDelivery {
    private(set) var receipts: [String: BudgetAlertRoute] = [:]
    func isAuthorized() async -> Bool { true }
    func send(id: String, title: String, body: String, route: StorageAlertRoute?) async throws {
        if case .budget(let route) = route { receipts[id] = route }
    }
}

@MainActor
struct BudgetAlertTests {
    @Test func cacheAndBundleSidebarSymbolsAreDistinctAndAvailable() {
        #expect(CleanupDestination.caches.systemImage != CleanupDestination.projectBundles.systemImage)
        #expect(NSImage(systemSymbolName: CleanupDestination.caches.systemImage, accessibilityDescription: nil) != nil)
        #expect(NSImage(systemSymbolName: CleanupDestination.projectBundles.systemImage, accessibilityDescription: nil) != nil)
    }

    @Test(arguments: [
        (12, 8, 5, 7, .under(1)), (12, 8, 3, 9, .over(1)), (12, 8, 4, 8, .atBudget),
        (12, 8, 0, 12, .over(4)), (0, 8, 0, 0, .under(8)), (7, 8, 7, 0, .under(8)),
        (5, 8, 6, nil, nil), (.max, .max - 1, 0, .max, .over(1))
    ] as [(UInt64, UInt64, UInt64, UInt64?, WorkspaceBudgetProjection.Balance?)])
    func workspaceEstimate(measured: UInt64, budget: UInt64, selected: UInt64, remaining: UInt64?,
                           balance: WorkspaceBudgetProjection.Balance?) {
        let preview = WorkspaceBudgetProjection(measured: measured, budget: budget, selected: selected)
        #expect(preview.remaining == remaining)
        #expect(preview.balance == balance)
        #expect((0...1).contains(preview.fraction(budget)))
    }
    @Test func windowConnectConsumesPendingOnceAndReceivesRepeatedLiveClicks() throws {
        let inbox = BudgetAlertHandoff()
        let first = try #require(BudgetAlertRoute("mobilebuildmcp:first"))
        let second = try #require(BudgetAlertRoute("mobilebuildmcp:second"))
        var received: [BudgetAlertRoute] = []
        inbox.receive(first)
        inbox.receive(second)
        inbox.connect { received.append($0) }
        #expect(received == [second])
        inbox.connect { received.append($0) }
        #expect(received == [second])
        inbox.receive(first)
        inbox.receive(first)
        #expect(received == [second, first, first])
    }

    @Test func onlyExplicitBudgetResponsesCanNavigate() throws {
        let route = try #require(BudgetAlertRoute("mobilebuildmcp:project:branch"))
        let content = UNMutableNotificationContent()
        route.attach(to: content)
        #expect(BudgetAlertRoute.notificationCategory.actions.map(\.identifier) == [BudgetAlertRoute.reviewAction])
        #expect(BudgetAlertRoute(content: content, action: UNNotificationDefaultActionIdentifier) == route)
        #expect(BudgetAlertRoute(content: content, action: BudgetAlertRoute.reviewAction) == route)
        #expect(BudgetAlertRoute(content: content, action: UNNotificationDismissActionIdentifier) == nil)
        #expect(BudgetAlertRoute(content: content, action: "unknown") == nil)
        content.categoryIdentifier = ""
        #expect(BudgetAlertRoute(content: content, action: BudgetAlertRoute.reviewAction) == nil)
        content.categoryIdentifier = BudgetAlertRoute.category
        for id in ["", "mobilebuildmcp:", "other:demo", "mobilebuildmcp:..", "mobilebuildmcp:a/b"] {
            content.userInfo = [BudgetAlertRoute.workspaceKey: id]
            #expect(BudgetAlertRoute(content: content, action: BudgetAlertRoute.reviewAction) == nil)
        }
    }

    #if DEBUG
    private let id = BudgetReviewFixture.id
    private func fixture(measured: Int = BudgetReviewFixture.maximum * 2) throws
        -> (CleanupModel, FakeCleanup, CaptureAlerts, BudgetAlertRoute) {
        let suite = "mac-cleanup-budget-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        // Volatile suite: never touch real user configuration or send system alerts.
        let fake = try FakeCleanup(auditData: BudgetReviewFixture.data(measured: measured))
        let alerts = CaptureAlerts()
        let model = CleanupModel(defaults: defaults, service: fake, notificationDelivery: alerts,
            loadPersistedData: false, startMonitoring: false, storage: MenuBarStorage(capacityReader: { (nil, nil) }))
        model.preferences.projectPolicies[id] = ProjectRetentionPolicy(maximumBytes: UInt64(BudgetReviewFixture.maximum))
        defaults.removePersistentDomain(forName: suite)
        return (model, fake, alerts, try #require(BudgetAlertRoute(id)))
    }

    @Test func duplicateLegacyIDsAcrossPathsAndExcludedBundlesCannotBeApproved() throws {
        var object = try #require(JSONSerialization.jsonObject(with: BudgetReviewFixture.data()) as? [String: Any])
        var rows = try #require(object["candidates"] as? [[String: Any]])
        var duplicate = rows[0]
        duplicate["path"] = "/private/tmp/unrelated"
        rows.append(duplicate)
        object["candidates"] = rows
        let payload = try JSONDecoder().decode(AuditPayload.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(ProjectBundleFindings(payload: payload, id: id, preferences: CleanupPreferences()) == nil)
        let valid = try JSONDecoder().decode(AuditPayload.self, from: BudgetReviewFixture.data())
        var preferences = CleanupPreferences()
        preferences.excludedPaths = [try #require(rows[0]["path"] as? String)]
        let scoped = try #require(ProjectBundleFindings(payload: valid, id: id, preferences: preferences))
        #expect(scoped.eligible.count == 1 && scoped.keeping.contains { $0.reason == AppStrings.bundleKeepingReason("excluded") })
    }

    @Test func onlyAConfirmedMoveFromTheReviewedWorkspaceMarksItsNextScan() throws {
        let payload = try JSONDecoder().decode(AuditPayload.self, from: BudgetReviewFixture.data())
        let space = try #require(payload.testProductWorkspaces?.first)
        let row = try #require(payload.candidates.first { $0.isRecommended && $0.path?.hasPrefix(space.path + "/") == true })
        func result(_ state: String) throws -> ApplyResult {
            try JSONDecoder().decode(ApplyResult.self, from: JSONSerialization.data(withJSONObject: [
                "applied_at": "fixture", "results": [["id": row.id, "result": state, "path": "/fixture/Trash/bundle"]],
                "note": "fixture"
            ]))
        }
        #expect(try CleanupModel.movedWorkspacePaths(in: payload, reviewed: [row], result: result("moved-to-trash")) == [space.path])
        #expect(try CleanupModel.movedWorkspacePaths(in: payload, reviewed: [], result: result("moved-to-trash")).isEmpty)
        #expect(try CleanupModel.movedWorkspacePaths(in: payload, reviewed: [row], result: result("unconfirmed")).isEmpty)
    }

    @Test func crossingSendsExactRouteAndColdOpenStartsOnlyAReadOnlyScan() async throws {
        let (model, fake, alerts, route) = try fixture(measured: BudgetReviewFixture.maximum)
        model.preferences.notificationsEnabled = true
        model.preferences.budgetAlertsEnabled = true
        model.openBudgetAlert(route)
        await model.scanTask?.value
        #expect(model.destination == .projectBundles && model.projectBundleFindings(for: id)?.eligible.isEmpty == true)
        #expect(await alerts.receipts.isEmpty)
        let second = try FakeCleanup(auditData: BudgetReviewFixture.data())
        await fake.replaceSession(second.session)
        model.scan()
        await model.scanTask?.value
        let delivered = await alerts.receipts
        #expect(delivered.count == 1 && delivered.values.first == route)
        model.openBudgetAlert(try #require(delivered.values.first))
        #expect(model.projectBundleFindings(for: id)?.eligible.count == 2)
        #expect(model.presentedReview == nil && model.scanTask == nil)
        #expect(await fake.appliedIDs.isEmpty)
    }

    @Test func exactSubsetNeverInheritsOtherProviderOrKeepingOrGlobalSelection() async throws {
        let (model, fake, _, route) = try fixture()
        model.scan()
        await model.scanTask?.value
        let other = try #require(model.candidates.first { $0.id.hasPrefix("xcodebuildmcp:") && $0.isRecommended })
        model.toggleSelection(other)
        model.openBudgetAlert(route)
        let snapshot = try #require(model.projectBundleFindings(for: id))
        #expect(snapshot.keeping.map(\.name) == ["busy.xctestproducts", "newest.xctestproducts", "today.xctestproducts", "unfinished.xctestproducts"])
        #expect(snapshot.keeping.map(\.kind) == [.protected, .retained, .recent, .incomplete])
        for kind in snapshot.keeping.map(\.kind) + [.excluded, .withinBudget, .unverified] {
            #expect(NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil) != nil)
        }
        #expect(snapshot.eligible.count == 2)
        let row = try #require(snapshot.eligible.first)
        model.reviewProjectBundles(id: id, chosen: [row.id, other.id])
        #expect(model.presentedReview == nil)
        model.reviewProjectBundles(id: id, chosen: [row.id])
        let first = try #require(model.presentedReview)
        #expect(first.candidates == [row] && first.scope == .projectBundles(id) && model.isCurrent(first))
        model.presentedReview = nil // Cancel leaves original checked group intact.
        #expect(model.selectedIDs == [other.id] && model.cleanupTask == nil)
        #expect(!model.applyReviewedSelection(first, checkedIDs: Set(first.candidates.map(\.id)), allowIrreversible: false))
        #expect(await fake.appliedIDs.isEmpty)
        model.reviewProjectBundles(id: id, chosen: [row.id])
        let approved = try #require(model.presentedReview)
        #expect(!model.applyReviewedSelection(approved, checkedIDs: Set(approved.candidates.map(\.id)), allowIrreversible: true))
        #expect(model.applyReviewedSelection(approved, checkedIDs: Set(approved.candidates.map(\.id)), allowIrreversible: false))
        await model.cleanupTask?.value
        #expect(await fake.appliedIDs == [[row.id]])
    }

    @Test func alertWaitsForOpenReviewAndRevalidatesAnExpiredScan() async throws {
        let (model, fake, _, route) = try fixture()
        model.scan()
        await model.scanTask?.value
        model.selectRecommended()
        model.presentSelectedReview()
        let original = try #require(model.presentedReview)
        let selection = model.selectedIDs
        model.openBudgetAlert(route)
        #expect(model.pendingBudgetRoute == route && model.presentedReview?.id == original.id)
        model.presentedReview = nil
        model.scanCompletedAt = .distantPast
        model.resumeBudgetAlert()
        #expect(model.scanTask != nil && model.pendingBudgetRoute == nil)
        await model.scanTask?.value
        #expect(model.destination == .projectBundles && model.selectedIDs == selection)
        model.openBudgetAlert(try #require(BudgetAlertRoute("mobilebuildmcp:removed")))
        #expect(model.projectBundleFindings(for: "mobilebuildmcp:removed") == nil)
        #expect(model.presentedReview == nil)
        model.preferences.projectPolicies[id] = nil
        model.openBudgetAlert(route)
        await model.scanTask?.value
        #expect(model.projectBundleFindings(for: id) == nil)
        #expect(await fake.appliedIDs.isEmpty)
    }
    #endif
}
