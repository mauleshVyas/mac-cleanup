//
//  CleanupModelTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//
import Foundation
import Testing
@testable import XcodeCleanupApp
@testable import XcodeCleanupCore

private enum FixtureError: Error { case expected }

actor FakeCleanup: CleanupOperations {
    let session: AuditSession
    private var nextSession: AuditSession?
    var delayed = false
    var applyOutcome: ApplyOutcome?
    var recheckOutcome: ScanRecheck?
    var appliedIDs: [[String]] = []
    private(set) var fullScans = 0
    private(set) var batchCalls: [[StagedTrashItem]] = []
    func preflightRestore(_ items: [StagedTrashItem]) async throws {
        guard BatchRestorePlan(items: items) != nil else { throw FixtureError.expected }
    }
    func restoreBatch(_ items: [StagedTrashItem]) async throws -> BatchRestoreResult {
        guard let first = items.first, let path = first.originalPath else { throw FixtureError.expected }
        batchCalls.append(items)
        return BatchRestoreResult(restored: [.init(trashPath: first.path, restoredPath: path)], failure: "simulated collision")
    }
    var continuation: CheckedContinuation<AuditSession, Error>?
    nonisolated let started: AsyncStream<Void>
    let events: AsyncStream<Void>.Continuation
    init(auditData: Data? = nil) throws {
        let stream = AsyncStream<Void>.makeStream()
        started = stream.stream; events = stream.continuation
        let payload = try JSONDecoder().decode(AuditPayload.self, from: auditData ?? Data(#"{"schema_version":2,"created_at":"fixture","host":"test","home":"/private/tmp/fixture","applications":"/Applications","candidate_bytes":4096,"actionable_bytes":4096,"bytes_by_risk":{},"candidates":[{"id":"fixture","category":"cache","label":"Fixture","path":"/private/tmp/nonexistent-mac-cleanup-fixture","bytes":4096,"risk":"regenerable","action":"trash-path","reason":"Fixture","evidence":[],"regeneration_cost":"Fixture","fingerprint":{"device":1,"inode":2,"uid":501,"modified_ns":3,"bytes":4096}}],"storage_measurements":[],"test_product_workspaces":[],"scan_issues":[]}"#.utf8))
        let directory = URL(fileURLWithPath: "/private/tmp").appendingPathComponent("mac-cleanup-model-" + UUID().uuidString)
        session = AuditSession(payload: payload, directoryURL: directory, auditURL: directory.appendingPathComponent("audit.json"),
                               reportURL: directory.appendingPathComponent("report.md"), freeBytes: 100, totalBytes: 1000)
    }
    func delayNext() { delayed = true }
    func replaceSession(_ session: AuditSession) { nextSession = session }
    func setOutcome(_ value: ApplyOutcome) { applyOutcome = value }
    func setRecheckOutcome(_ value: ScanRecheck) { recheckOutcome = value }
    func complete() { continuation?.resume(returning: nextSession ?? session); continuation = nil }
    func audit(scanRoots: [URL], preferences: CleanupPreferences, requireIdle: Bool,
               progress: @escaping @Sendable (ScanStage) -> Void) async throws -> AuditSession {
        fullScans += 1
        progress(.bundles)
        if delayed {
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                events.yield(())
            }
        }
        return nextSession ?? session
    }
    func recheck(_ issue: ScanIssue, preferences: CleanupPreferences,
                 progress: @escaping @Sendable (ScanStage) -> Void) async throws -> ScanRecheck {
        if let recheckOutcome { return recheckOutcome }
        return try JSONDecoder().decode(ScanRecheck.self, from: Data(#"{"recheck":true,"group":"caches","scan_issues":[]}"#.utf8))
    }
    func apply(auditSession: AuditSession, selectedIDs: [String], allowIrreversibleSimulatorDeletion: Bool) async throws -> ApplyOutcome {
        appliedIDs.append(selectedIDs)
        guard let applyOutcome else { throw FixtureError.expected }
        return applyOutcome
    }
    func restore(_ item: StagedTrashItem) async throws -> TrashRestoreResult { throw FixtureError.expected }
    func permanentlyDelete(_ items: [StagedTrashItem]) async throws -> PermanentDeleteResult { throw FixtureError.expected }
}

private actor FakeNotifications: StorageNotificationDelivery {
    var fail = false
    var sent: [String] = []
    func isAuthorized() async -> Bool { true }
    func setFailure(_ value: Bool) { fail = value }
    func send(id: String, title: String, body: String, route: StorageAlertRoute?) async throws {
        if fail { throw FixtureError.expected }
        sent.append(id)
    }
}

@MainActor
struct CleanupModelTests {
    @Test func damagedPreferencesNeverAuthorizeDefaultRules() async throws {
        let suite = "mac-cleanup-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "cleanup.preferences.v1"
        let damaged = Data(#"{"excludedPaths":"not-an-array"}"#.utf8)
        defaults.set(damaged, forKey: key)
        let model = model(defaults: defaults, service: try FakeCleanup())
        #expect(!model.canStartQuickCleanup)
        model.scan()
        await model.scanTask?.value
        #expect(!model.isDiscoveryCurrent)
        model.preferences.checkIntervalHours = 8
        #expect(defaults.data(forKey: key) == damaged)
        model.retrySavedPreferences()
        #expect(model.savedPreferencesUnreadable)
        var repaired = CleanupPreferences()
        repaired.excludedPaths = ["/private/tmp/keep-fixture"]
        defaults.set(try JSONEncoder().encode(repaired), forKey: key)
        model.retrySavedPreferences()
        #expect(!model.savedPreferencesUnreadable)
        #expect(model.preferences.excludes(path: "/private/tmp/keep-fixture/subfolder"))
        #expect(!model.isDiscoveryCurrent)
    }

    @Test func confirmedPreferenceResetPreservesOriginalAndDoesNotStartCleanup() throws {
        let suite = "mac-cleanup-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "cleanup.preferences.v1"
        defaults.set("unrecognized", forKey: key)
        let model = model(defaults: defaults, service: try FakeCleanup())
        #expect(model.savedPreferencesUnreadable)
        model.resetUnreadablePreferences()
        #expect(!model.savedPreferencesUnreadable)
        #expect(defaults.string(forKey: key + ".beforeReset") == "unrecognized")
        let saved = try #require(defaults.data(forKey: key))
        #expect(try JSONDecoder().decode(CleanupPreferences.self, from: saved) == CleanupPreferences())
        #expect(model.auditSession == nil && model.cleanupTask == nil && model.scanTask == nil)
    }

    @Test func damagedTrashHistoryBlocksMutationButAllowsScanningAndReadOnlyRetry() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let damaged = Data("{".utf8)
        try damaged.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let suite = "mac-cleanup-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = try FakeCleanup()
        let model = CleanupModel(defaults: defaults, service: service, loadPersistedData: false,
                                 startMonitoring: false, storage: MenuBarStorage(capacityReader: { (10, 20) }),
                                 stagedStoreURL: file)
        #expect(model.stagedHistoryError != nil)
        #expect(!model.canStartQuickCleanup)
        model.scan()
        await model.scanTask?.value
        #expect(model.isDiscoveryCurrent)
        model.selectRecommended()
        model.presentSelectedReview()
        #expect(model.presentedReview == nil)
        model.isShowingError = false
        model.reloadStagedHistory()
        #expect(try Data(contentsOf: file) == damaged)
        #expect(model.stagedHistoryError != nil)
        try Data("[]".utf8).write(to: file)
        model.reloadStagedHistory()
        #expect(model.stagedHistoryError == nil)
        #expect(model.canStartQuickCleanup)
        model.presentSelectedReview()
        let review = try #require(model.presentedReview)
        #expect(review.candidates.map(\.id) == ["fixture"])
        try damaged.write(to: file)
        #expect(!model.applyReviewedSelection(review, checkedIDs: Set(review.candidates.map(\.id)), allowIrreversible: false))
        #expect(model.presentedReview == nil && model.stagedHistoryError != nil)
        #expect(try Data(contentsOf: file) == damaged)
        #expect(await service.appliedIDs.isEmpty)
    }

    private func model(defaults: UserDefaults, service: FakeCleanup, notifications: FakeNotifications = FakeNotifications()) -> CleanupModel {
        CleanupModel(defaults: defaults, service: service, notificationDelivery: notifications,
                     loadPersistedData: false, startMonitoring: false,
                     storage: MenuBarStorage(capacityReader: { (100, 1000) }))
    }

    @Test(.timeLimit(.minutes(1))) func cancelledLateCompletionKeepsOldDisplayButRevokesAuthorityAndHistory() async throws {
        let suite = "mac-cleanup-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = try FakeCleanup()
        let model = model(defaults: defaults, service: service)
        model.scan(); await model.scanTask?.value
        #expect(model.isDiscoveryCurrent)
        let historyCount = model.history.snapshots.count
        let oldURL = model.auditSession?.auditURL
        await service.delayNext()
        model.scan()
        var iterator = service.started.makeAsyncIterator()
        _ = await iterator.next()
        model.cancelScan()
        await service.complete() // Deliberately returns success despite cancellation.
        await model.scanTask?.value
        #expect(model.auditSession?.auditURL == oldURL)
        #expect(!model.isDiscoveryCurrent)
        #expect(!model.isWorking)
        #expect(model.history.snapshots.count == historyCount)
        #expect(model.presentedReview == nil)
        #expect(model.statusMessage == AppStrings.scanCancelled)
    }

    @Test(.timeLimit(.minutes(1))) func failedApprovedMutationCannotKeepPreMutationAuthority() async throws {
        let suite = "mac-cleanup-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = model(defaults: defaults, service: try FakeCleanup())
        model.scan(); await model.scanTask?.value
        model.selectedIDs = ["fixture"]
        model.presentSelectedReview()
        let review = try #require(model.presentedReview)
        let accepted = model.applyReviewedSelection(review, checkedIDs: Set(review.candidates.map(\.id)), allowIrreversible: false)
        #expect(accepted)
        #expect(!model.isDiscoveryCurrent)
        await model.cleanupTask?.value
        #expect(!model.isDiscoveryCurrent)
        #expect(!model.isCurrent(review))
        #expect(model.isShowingError)
        #expect(model.auditSession == nil)
        #expect(model.scanTask == nil) // Don't put a scan error on top of a mutation error.
        model.isShowingError = false
        model.resumeCleanupRefresh()
        await model.scanTask?.value
        #expect(!model.isDiscoveryCurrent && model.candidates.isEmpty) // The fake returns the retired audit.
        #expect(model.recheckMessage == AppStrings.cleanupStaleAudit)
    }

    @Test(.timeLimit(.minutes(1))) func scopedRecheckCannotCreateHistoryOrCleanupAuthority() async throws {
        let suite = "mac-cleanup-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = model(defaults: defaults, service: try FakeCleanup())
        model.scan(); await model.scanTask?.value
        let count = model.history.snapshots.count
        let issue = try JSONDecoder().decode(ScanIssue.self, from: Data(#"{"id":"fixture","kind":"activity","group":"caches","source":"fixture","detail":"fixture"}"#.utf8))
        model.recheck(issue); await model.scanTask?.value
        #expect(!model.isDiscoveryCurrent)
        #expect(model.history.snapshots.count == count)
        #expect(model.recheckMessage == AppStrings.recheckNoLongerReported)
    }

    @Test func previewsNeverDeliverAndFailedDeliveryDoesNotConsumeCooldown() async throws {
        let suite = "mac-cleanup-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let notifications = FakeNotifications()
        let model = CleanupModel(defaults: defaults, service: try FakeCleanup(), notificationDelivery: notifications,
                                 loadPersistedData: false, startMonitoring: false,
                                 storage: MenuBarStorage(capacityReader: { (2_000_000_000, 100_000_000_000) }))
        model.preferences.notificationsEnabled = true
        model.previewNotifications()
        #expect(await notifications.sent.isEmpty)
        #expect(model.notificationState.lastLowSpaceSentAt == nil)
        await notifications.setFailure(true)
        await model.sendStorageNotifications()
        #expect(model.notificationState.lastLowSpaceSentAt == nil)
        await notifications.setFailure(false)
        await model.sendStorageNotifications()
        #expect(await notifications.sent == ["mac-cleanup.lowSpace"])
        #expect(model.notificationState.lastLowSpaceSentAt != nil)
        await model.sendStorageNotifications()
        #expect(await notifications.sent.count == 1)
    }

    @Test func busyOnlyCleanupPresentsResultsAndNeverRetriesWithoutNewApproval() async throws {
        let suite = "mac-cleanup-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = try FakeCleanup()
        let model = model(defaults: defaults, service: service)
        let result = try JSONDecoder().decode(ApplyResult.self, from: Data(#"{"applied_at":"fixture","results":[],"free_bytes_before":100,"free_bytes_after":100,"immediate_reclaimed_bytes":0,"note":"fixture","skipped":[{"id":"fixture","label":"Fixture","path":"/private/tmp/nonexistent-mac-cleanup-fixture","reason":"An app is using this path."}],"not_attempted_ids":[]}"#.utf8))
        await service.setOutcome(ApplyOutcome(result: result, stagedItems: [], trackingWarning: nil))
        model.scan(); await model.scanTask?.value
        model.selectedIDs = ["fixture"]
        model.presentSelectedReview()
        let review = try #require(model.presentedReview)
        let accepted = model.applyReviewedSelection(review, checkedIDs: Set(review.candidates.map(\.id)), allowIrreversible: false)
        #expect(accepted)
        await model.cleanupTask?.value
        let report = try #require(model.presentedCleanupReport)
        #expect(report.title == AppStrings.cleanupSkippedTitle)
        #expect(report.noMovesMessage == AppStrings.cleanupNothingMoved)
        #expect(report.skipped.map(\.id) == ["fixture"])
        #expect(report.deleted.isEmpty && report.moved.isEmpty && report.unfinished.isEmpty)
        #expect(model.stagedItems.isEmpty)
        #expect(!model.isShowingError)
        #expect(model.selectedIDs.isEmpty)
        #expect(!model.isDiscoveryCurrent)
        #expect(model.isPresentingPrompt)
        let acceptedAgain = model.applyReviewedSelection(review, checkedIDs: Set(review.candidates.map(\.id)), allowIrreversible: false)
        #expect(!acceptedAgain)
        model.scan() // Report presentation must block scheduled/manual reentry.
        #expect(model.scanTask == nil)
        model.rescanAfterCleanupReport()
        await model.scanTask?.value
        #expect(model.presentedCleanupReport == nil)
        #expect(model.lastCleanupReport?.id == report.id)
        #expect(await service.appliedIDs == [["fixture"]])
        #expect(model.isDiscoveryCurrent)
        model.showLastCleanupReport()
        #expect(model.presentedCleanupReport?.id == report.id)
    }

    @Test func confirmedMovesStayTrackedWhenAnotherSafetyCheckFails() async throws {
        let suite = "mac-cleanup-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = try FakeCleanup()
        let model = model(defaults: defaults, service: service)
        let result = try JSONDecoder().decode(ApplyResult.self, from: Data(#"{"applied_at":"fixture","results":[{"id":"fixture","result":"moved-to-trash","path":"/private/tmp/fictional-trash/fixture"}],"free_bytes_before":100,"free_bytes_after":100,"immediate_reclaimed_bytes":0,"note":"fixture","failure":"Later item changed identity.","skipped":[],"not_attempted_ids":[]}"#.utf8))
        let item = StagedTrashItem(candidateID: "fixture", label: "Fixture", path: "/private/tmp/fictional-trash/fixture", logicalBytes: 4096,
                                   device: 1, inode: 2, owner: 501, modifiedNanoseconds: 3, stagedAt: .now)
        await service.setOutcome(ApplyOutcome(result: result, stagedItems: [item], trackingWarning: nil))
        model.scan(); await model.scanTask?.value
        model.selectedIDs = ["fixture"]
        model.presentSelectedReview()
        let review = try #require(model.presentedReview)
        let accepted = model.applyReviewedSelection(review, checkedIDs: Set(review.candidates.map(\.id)), allowIrreversible: false)
        #expect(accepted)
        await model.cleanupTask?.value
        let report = try #require(model.presentedCleanupReport)
        #expect(report.moved.map(\.id) == ["fixture"])
        #expect(report.noMovesMessage == nil)
        #expect(report.title == AppStrings.cleanupStoppedTitle)
        #expect(report.problems == ["Later item changed identity."])
        #expect(model.stagedItems == [item])
        #expect(!model.isDiscoveryCurrent)
        #expect(!model.isShowingError)
    }

    @Test func exactBusyPathRecheckKeepsOtherIssuesAndRecognizesChangedIssueID() async throws {
        let suite = "mac-cleanup-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = try FakeCleanup()
        let model = model(defaults: defaults, service: service)
        model.scan(); await model.scanTask?.value
        let issues = try JSONDecoder().decode([ScanIssue].self, from: Data(#"[{"id":"open-path:old-candidate","kind":"open-path","group":"paths","source":"fixture","path":"/private/tmp/fixture-one","detail":"busy"},{"id":"open-path:other","kind":"open-path","group":"paths","source":"other","path":"/private/tmp/fixture-two","detail":"busy"}]"#.utf8))
        model.scanIssues = issues
        let result = try JSONDecoder().decode(ScanRecheck.self, from: Data(#"{"recheck":true,"group":"paths","scan_issues":[{"id":"open-path:/private/tmp/fixture-one","kind":"open-path","group":"paths","source":"fixture","path":"/private/tmp/fixture-one","detail":"still busy"}]}"#.utf8))
        await service.setRecheckOutcome(result)
        model.recheck(issues[0]); await model.scanTask?.value
        #expect(model.scanIssues.count == 2)
        #expect(model.scanIssues.contains(issues[1]))
        #expect(model.scanIssues.contains(result.issues[0]))
        #expect(model.recheckMessage == AppStrings.recheckStillBlocked)
        #expect(!model.isDiscoveryCurrent)
    }
}
