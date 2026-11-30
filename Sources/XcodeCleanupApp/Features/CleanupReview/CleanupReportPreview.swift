//
//  CleanupReportPreview.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//
#if DEBUG
import Foundation
import UserNotifications
@testable import XcodeCleanupCore

/// Developer-only UI rehearsal. No production preferences, files, notifications,
/// or cleanup services are used; this entire implementation is absent in Release.
@MainActor
enum CleanupReportPreview {
    static let suite = "com.codex.mac-cleanup.result-preview"
    static func makeModel(mode: String, instance: UUID? = nil) throws -> CleanupModel {
        let suite = instance.map { Self.suite + "." + $0.uuidString } ?? Self.suite
        guard let defaults = UserDefaults(suiteName: suite) else { throw PreviewError.disabled }
        defaults.removePersistentDomain(forName: suite)
        let budget = mode == "budget-alert" || mode == "workspace-growth"
        let watchBanner = mode == "ready-watch-banner" && Bundle.main.bundleIdentifier == "com.codex.mac-cleanup.budget-fixture"
        let cleanupRefresh = mode == "cleanup-refresh"
        let criticalPermanent = mode == "critical-space-permanent"
        let critical = criticalPermanent || ["critical-space", "critical-space-banner"].contains(mode)
        let criticalBanner = mode == "critical-space-banner" && Bundle.main.bundleIdentifier == "com.codex.mac-cleanup.budget-fixture"
        let service = try PreviewOperations(selection: ["selection", "retry-review", "ready-watch", "planner"].contains(mode) || watchBanner || cleanupRefresh || critical,
                                            budget: budget, systemData: mode == "system-data", cleanupRefresh: cleanupRefresh || critical,
                                            uninstall: mode == "uninstall", criticalPermanent: criticalPermanent)
        let model = CleanupModel(defaults: defaults, service: service, notificationDelivery: PreviewNotifications(watchBanner: watchBanner, criticalBanner: criticalBanner),
                                 uninstaller: service, loadPersistedData: false, startMonitoring: false,
                                 storage: MenuBarStorage(capacityReader: {
                                     if critical { return (criticalPermanent ? 998_500_000 : 999_500_000, 100_000_000_000) }
                                     return mode == "growth" ? (nil, nil) : (UInt64(mode == "planner" ? 14 : 20) * 1_073_741_824, 100 * 1_073_741_824)
                                 }), plannerVolumeDevice: 1, inspectStaged: { item in
                                     guard mode == "staged-presence" else { return .present }
                                     return item.candidateID == "gone" ? .missing : (item.candidateID == "unknown" ? .unverified : .present)
                                 })
        if critical {
            model.preferences.notificationsEnabled = true
            model.scan()
            return model
        } else if mode == "uninstall" {
            model.destination = .applications
            model.scan()
            return model
        } else if mode == "system-data" {
            model.destination = .systemData
            model.scan()
            return model
        } else if mode == "planner" {
            model.scan()
            return model
        } else if mode == "retry-review" || mode == "ready-watch" || watchBanner {
            let original = service.session.payload.candidates.filter(\.isRecommended)
            guard let review = CleanupReview(auditURL: URL(fileURLWithPath: "/fixture/previous-audit.json"), candidates: original),
                  let first = original.first, let last = original.last, first.id != last.id else { throw PreviewError.disabled }
            let value: [String: Any] = ["applied_at": "fixture", "results": [],
                "skipped": [["id": last.id, "path": last.path ?? "", "label": last.label, "kind": "busy", "reason": AppStrings.cleanupPreviewBusy]],
                "failure": AppStrings.cleanupPreviewFailure, "not_attempted_ids": [first.id], "note": AppStrings.cleanupPreviewLabel]
            let result = try JSONDecoder().decode(ApplyResult.self, from: JSONSerialization.data(withJSONObject: value))
            let report = CleanupRunReport(result: result, approved: original, warnings: [])
            model.lastCleanupReport = report
            model.presentedCleanupReport = report
            if mode == "ready-watch" || watchBanner {
                model.readyWatches.prepare(report: report, approved: original, result: result,
                                           payload: service.session.payload, policy: model.preferences)
            }
            model.rememberUnfinished(report: report, review: review, result: result, payload: service.session.payload,
                                     policy: model.preferences, project: nil)
            if watchBanner {
                model.readyWatches.add(last.id, report: report.id)
                model.presentedCleanupReport = nil
                model.preferences.notificationsEnabled = true
                model.preferences.scheduledChecksEnabled = true
                model.preferences.quietHoursEnabled = false
                model.runScan(forQuickCleanup: false, scheduled: true)
            }
            return model
        } else if mode == "session-restore" {
            let session = UUID().uuidString
            let items = ["first", "second"].enumerated().map { index, name in
                StagedTrashItem(candidateID: name, label: name, path: "/fixture/Trash/" + name, logicalBytes: 100,
                                device: 1, inode: UInt64(index + 1), owner: 501, modifiedNanoseconds: 1,
                                stagedAt: .now, originalPath: "/fixture/source/" + name, cleanupSessionID: session)
            }
            let json: [String: Any] = ["applied_at": "fixture", "note": "",
                                       "results": items.map { ["id": $0.candidateID, "result": "moved-to-trash", "path": $0.path] },
                                       "free_bytes_before": 100, "free_bytes_after": 100]
            let result = try JSONDecoder().decode(ApplyResult.self, from: JSONSerialization.data(withJSONObject: json))
            model.journal.record(CleanupRunReport(result: result, approved: [], warnings: []), kind: .cleanup, tracked: items)
            model.stagedItems = items
            model.destination = .journal
            return model
        } else if mode == "staged-presence" {
            model.stagedItems = [
                ("ok", AppStrings.cleanupPreviewCache), ("gone", AppStrings.cleanupPreviewLog),
                ("unknown", AppStrings.cleanupPreviewPending)
            ].map { id, label in
                StagedTrashItem(candidateID: id, label: label, path: "/fixture/Trash/" + id,
                                logicalBytes: 3 * 1_073_741_824, device: 1, inode: 1, owner: 1,
                                modifiedNanoseconds: 1, stagedAt: .distantPast, originalPath: "/fixture/source/" + id)
            }
            model.destination = .staged
            return model
        }
        if budget {
            model.preferences.projectPolicies[BudgetReviewFixture.id] = ProjectRetentionPolicy(maximumBytes: UInt64(BudgetReviewFixture.maximum))
            if mode == "workspace-growth", let space = service.session.payload.testProductWorkspaces?.first {
                model.destination = .growth
                model.scan()
                Task { @MainActor in
                    await model.scanTask?.value
                    let scope = service.session.payload.host + "|" + service.session.payload.home
                    let now = Date()
                    for (index, size) in [nil, 2, 5, 8].enumerated() {
                        let rows = size.map { [StorageMeasurement(id: "storage:" + space.path, label: space.name,
                            category: space.provider + " test products", project: space.name, path: space.path, bytes: UInt64($0) * 1_048_576)] } ?? []
                        model.history.record(.init(id: "fixture-trend-\(index)", date: now.addingTimeInterval(Double(index + 1)),
                                                   scope: scope, measurements: rows, postCleanupWorkspacePaths: index == 1 ? [space.path] : nil))
                    }
                }
            }
            return model
        } else if mode == "selection" || cleanupRefresh {
            model.destination = .caches
            model.scan()
            return model
        } else if mode == "growth" {
            func measurement(_ id: String, label: String, mib: UInt64) -> StorageMeasurement {
                StorageMeasurement(id: id, label: label, category: AppStrings.caches,
                                   path: "/private/tmp/mac-cleanup-growth-preview/" + id, bytes: mib * 1_048_576)
            }
            let before = [
                measurement("increase", label: AppStrings.qaGrowthIncrease, mib: 2),
                measurement("decrease", label: AppStrings.qaGrowthDecrease, mib: 5),
                measurement("unchanged", label: AppStrings.qaGrowthUnchanged, mib: 3)
            ]
            let after = [
                measurement("increase", label: AppStrings.qaGrowthIncrease, mib: 10),
                measurement("decrease", label: AppStrings.qaGrowthDecrease, mib: 1),
                before[2],
                measurement("new", label: AppStrings.qaGrowthNew, mib: 30)
            ]
            let now = Date()
            let scope = service.session.payload.host + "|" + service.session.payload.home
            model.history.record(.init(id: "before", date: now.addingTimeInterval(-3600), scope: scope, measurements: before))
            model.history.record(.init(id: "after", date: now, scope: scope, measurements: after))
            model.destination = .growth
            return model
        }
        let candidates = try [
            ("cache", AppStrings.cleanupPreviewCache), ("busy", AppStrings.cleanupPreviewLog),
            ("pending", AppStrings.cleanupPreviewPending),
        ].map { id, label in
            try JSONDecoder().decode(CleanupCandidate.self, from: JSONSerialization.data(withJSONObject: [
                "id": id, "label": label, "category": "fixture", "path": "/private/tmp/mac-cleanup-preview/" + id,
                "bytes": id == "cache" ? 3 * 1_073_741_824 : 0, "risk": "preserve", "action": "report-only", "reason": AppStrings.cleanupPreviewLabel,
                "evidence": [], "regeneration_cost": AppStrings.cleanupPreviewLabel,
            ]))
        }
        var value: [String: Any] = [
            "applied_at": "fixture", "results": [], "skipped": [], "not_attempted_ids": [],
            "free_bytes_before": 100, "free_bytes_after": 100, "immediate_reclaimed_bytes": 0,
            "note": AppStrings.cleanupPreviewLabel,
        ]
        value["skipped"] = [["id": "busy", "label": AppStrings.cleanupPreviewLog,
                             "path": "/private/tmp/mac-cleanup-preview/busy", "reason": AppStrings.cleanupPreviewBusy]]
        if mode != "busy" {
            value["results"] = [["id": "cache", "result": "moved-to-trash", "path": "/private/tmp/mac-cleanup-preview/Trash/cache"]]
        }
        if mode == "stopped" { value["failure"] = AppStrings.cleanupPreviewFailure }
        let report: CleanupRunReport
        if mode == "receipt-deleted" {
            let reviewed = candidates.prefix(2).map {
                StagedTrashItem(candidateID: $0.id, label: $0.label, path: "/fixture/Trash/" + $0.id,
                                logicalBytes: $0.bytes, device: 1, inode: 1, owner: nil,
                                modifiedNanoseconds: nil, stagedAt: .distantPast)
            }
            report = CleanupRunReport(deletion: .init(deletedPaths: [reviewed[0].path], missingPaths: [reviewed[1].path],
                                                       logicalBytes: reviewed[0].logicalBytes, freeBytesBefore: nil,
                                                       freeBytesAfter: 21 * 1_073_741_824, failure: nil),
                                      reviewed: reviewed, warnings: [])
        } else {
            var approved = candidates.filter { mode == "stopped" || $0.id == "busy" || mode != "busy" && $0.id == "cache" }
            if mode == "receipt-trash" {
                value["skipped"] = []
                value["free_bytes_before"] = 20 * 1_073_741_824
                value["free_bytes_after"] = 20 * 1_073_741_824
                approved = candidates.filter { $0.id == "cache" }
            }
            let result = try JSONDecoder().decode(ApplyResult.self, from: JSONSerialization.data(withJSONObject: value))
            report = CleanupRunReport(result: result, approved: approved, warnings: [])
        }
        model.lastCleanupReport = report
        model.lastOutcomeMessage = report.summary
        model.presentedCleanupReport = report
        return model
    }

    static func clearPreferences(instance: UUID? = nil) {
        let domain = instance.map { suite + "." + $0.uuidString } ?? suite
        UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain)
    }
}

private enum PreviewError: Error { case disabled }
private actor PreviewOperations: CleanupOperations, ApplicationUninstalling {
    func preflightRestore(_ items: [StagedTrashItem]) async throws {
        guard items.count == 2, items.allSatisfy({ $0.path.hasPrefix("/fixture/Trash/") }) else { throw PreviewError.disabled }
    }
    nonisolated let session: AuditSession
    private let cleanupRefresh: Bool
    private let uninstall: Bool
    private let criticalPermanent: Bool
    private var simulatedPermanentReceipts: [StagedTrashItem] = []
    private var issuedAppReview: ApplicationUninstallReview?
    private var postMoveSession: AuditSession?

    init(selection: Bool, budget: Bool, systemData: Bool, cleanupRefresh: Bool, uninstall: Bool, criticalPermanent: Bool) throws {
        self.cleanupRefresh = cleanupRefresh
        self.uninstall = uninstall
        self.criticalPermanent = criticalPermanent
        session = try Self.makeSession(selection: selection, budget: budget, systemData: systemData, cleanupRefresh: cleanupRefresh, uninstall: uninstall)
    }

    func review(_ candidate: CleanupCandidate, excludedPaths: [String]) throws -> ApplicationUninstallReview {
        guard uninstall, postMoveSession == nil, session.payload.candidates == [candidate],
              candidate.path == "/fixture/Applications/Example Notebook.app" else { throw PreviewError.disabled }
        var policy = CleanupPreferences()
        policy.excludedPaths = excludedPaths
        let items: [ApplicationLeftover] = [
            .fixture(path: "/fixture/Library/Caches/org.example.notebook", kind: .cache, bytes: 2048),
            .fixture(path: "/fixture/Library/Preferences/org.example.notebook.plist", kind: .preferences, bytes: 1024),
            .fixture(path: "/fixture/Library/Application Support/org.example.notebook", kind: .support, bytes: 8192)
        ]
        let review = ApplicationUninstallReview.fixture(candidate: candidate, bundleIdentifier: "org.example.notebook",
                                                       leftovers: items.filter { !policy.excludes(path: $0.path) })
        issuedAppReview = review
        return review
    }

    func moveToTrash(_ review: ApplicationUninstallReview, selectedLeftoverIDs: Set<String>) throws -> ApplicationUninstallOutcome {
        guard let candidate = session.payload.candidates.first, uninstall, postMoveSession == nil, issuedAppReview == review,
              selectedLeftoverIDs.isSubset(of: Set(review.leftovers.map(\.id))) else { throw PreviewError.disabled }
        let chosen = review.leftovers.filter { selectedLeftoverIDs.contains($0.id) }
        postMoveSession = try Self.makeSession(selection: false, budget: false, systemData: false, cleanupRefresh: false, movedIDs: [candidate.id])
        // Simulate one target changing after review; never perform a real Trash operation.
        return .init(movedLeftoverPaths: chosen.filter { $0.kind != .support }.map(\.path),
                     keptLeftoverPaths: chosen.filter { $0.kind == .support }.map(\.path))
    }

    private static func makeSession(selection: Bool, budget: Bool, systemData: Bool,
                                    cleanupRefresh: Bool, uninstall: Bool = false, movedIDs: Set<String> = []) throws -> AuditSession {
        let root = URL(fileURLWithPath: cleanupRefresh ? "/private/tmp/mac-cleanup-refresh-preview" : "/private/tmp/mac-cleanup-preview")
        let fixtureRoot = root.path + "/"
        var candidates: [[String: Any]] = selection ? [
            ("cache", AppStrings.cleanupPreviewCache, false), ("other", AppStrings.cleanupPreviewOther, false),
            ("protected", AppStrings.cleanupPreviewProtected, true)
        ].enumerated().compactMap { index, entry in
            let (id, label, locked) = entry
            guard !movedIDs.contains("cache:" + id) else { return nil }
            return ["id": "cache:" + id, "label": label, "category": "Caches", "path": fixtureRoot + id,
                    "bytes": 1048576, "risk": locked ? "preserve" : "regenerable", "action": locked ? "report-only" : "trash-path",
                    "reason": AppStrings.cleanupPreviewLabel, "evidence": [], "regeneration_cost": AppStrings.cleanupPreviewLabel,
                    "fingerprint": ["device": 1, "inode": index + 1, "uid": 501, "modified_ns": 3, "bytes": 1048576]]
        } : []
        if uninstall {
            candidates.append(["id": "installed-app:Example Notebook.app:7", "category": AppStrings.applications,
                               "label": AppStrings.qaUninstallApp, "path": "/fixture/Applications/Example Notebook.app",
                               "identifier": "org.example.notebook", "bytes": 4096, "risk": "preserve", "action": "report-only",
                               "reason": AppStrings.cleanupPreviewLabel, "evidence": [], "regeneration_cost": AppStrings.cleanupPreviewLabel,
                               "fingerprint": ["device": 1, "inode": 7, "uid": 501, "modified_ns": 1, "bytes": 4096]])
        }
        let measured: [[String: Any]] = systemData ? ["build", "build/nested", "logs"].enumerated().map { index, path in
            ["id": "storage:" + fixtureRoot + path, "label": path, "category": AppStrings.cleanupPreviewCache,
             "path": fixtureRoot + path, "bytes": (3 - index) * 1_048_576]
        } : []
        let issues: [[String: Any]] = systemData ? [["id": "denied", "kind": "measurement", "group": "access",
            "source": "mail", "path": fixtureRoot + "unreadable", "detail": AppStrings.coverageNotes]] : []
        let data = try budget ? BudgetReviewFixture.data() : JSONSerialization.data(withJSONObject: [
            "schema_version": 2, "created_at": "fixture", "host": "fixture", "home": root.path,
            "applications": "/Applications", "candidate_bytes": 0, "actionable_bytes": 0, "bytes_by_risk": [:], "candidates": candidates,
            "storage_measurements": measured, "scan_issues": issues
        ])
        let payload = try JSONDecoder().decode(AuditPayload.self, from: data)
        return AuditSession(payload: payload, directoryURL: root, auditURL: root.appendingPathComponent(movedIDs.isEmpty ? "audit.json" : "post-move-audit.json"),
                            reportURL: root.appendingPathComponent("report.md"), freeBytes: 100, totalBytes: 1000)
    }
    func audit(scanRoots: [URL], preferences: CleanupPreferences, requireIdle: Bool,
               progress: @escaping @Sendable (ScanStage) -> Void) async throws -> AuditSession { postMoveSession ?? session }
    func recheck(_ issue: ScanIssue, preferences: CleanupPreferences,
                 progress: @escaping @Sendable (ScanStage) -> Void) async throws -> ScanRecheck { throw PreviewError.disabled }
    func apply(auditSession: AuditSession, selectedIDs: [String], allowIrreversibleSimulatorDeletion: Bool) async throws -> ApplyOutcome {
        guard !allowIrreversibleSimulatorDeletion else { throw PreviewError.disabled }
        if cleanupRefresh {
            // Ordinary cleanup accepts only the first fixture row. The final-review
            // rehearsal can also stage both exact fake receipts, then narrow them there.
            let permittedID = criticalPermanent ? "cache:other" : "cache:cache"
            let bothCriticalRows = criticalPermanent && selectedIDs.sorted() == ["cache:cache", "cache:other"]
            guard postMoveSession == nil, selectedIDs == [permittedID] || bothCriticalRows,
                  auditSession.auditURL == session.auditURL else {
                throw PreviewError.disabled
            }
        }
        let items = try selectedIDs.map { id -> StagedTrashItem in
            guard let item = session.payload.candidates.first(where: { $0.id == id && $0.isRecommended }),
                  let fp = item.fingerprint else { throw PreviewError.disabled }
            return StagedTrashItem(candidateID: id, label: item.label, path: session.directoryURL.appendingPathComponent("Trash/" + id).path,
                logicalBytes: item.bytes, device: fp.device, inode: fp.inode, owner: fp.owner,
                modifiedNanoseconds: fp.modifiedNanoseconds, stagedAt: .now, originalPath: item.path, cleanupSessionID: "fixture")
        }
        let result = try JSONDecoder().decode(ApplyResult.self, from: JSONSerialization.data(withJSONObject: [
            "applied_at": "fixture", "results": items.map { ["id": $0.candidateID, "path": $0.path, "result": "moved-to-trash"] },
            "note": AppStrings.cleanupPreviewLabel
        ]))
        if cleanupRefresh {
            postMoveSession = try Self.makeSession(selection: true, budget: false, systemData: false,
                                                   cleanupRefresh: true, movedIDs: Set(selectedIDs))
            if criticalPermanent { simulatedPermanentReceipts = items }
        }
        return ApplyOutcome(result: result, stagedItems: items, trackingWarning: nil)
    }
    func restore(_ item: StagedTrashItem) async throws -> TrashRestoreResult { throw PreviewError.disabled }
    func permanentlyDelete(_ items: [StagedTrashItem]) async throws -> PermanentDeleteResult {
        // Even if two rows were staged, accept only the exact second fixture
        // receipt issued by this actor. Never touch the filesystem.
        guard criticalPermanent, items.count == 1, let item = items.first,
              items == simulatedPermanentReceipts.filter({ $0.candidateID == "cache:other" }) else {
            throw PreviewError.disabled
        }
        simulatedPermanentReceipts = []
        return .init(deletedPaths: [item.path], missingPaths: [], logicalBytes: item.logicalBytes,
                     freeBytesBefore: nil, freeBytesAfter: nil, failure: nil)
    }
}
private struct PreviewNotifications: StorageNotificationDelivery {
    var watchBanner = false
    var criticalBanner = false
    func isAuthorized() async -> Bool {
        guard watchBanner || criticalBanner else { return false }
        return await SystemStorageNotificationDelivery().isAuthorized()
    }
    func sendReadyReview(_ id: UUID) async throws {
        guard watchBanner, Bundle.main.bundleIdentifier == "com.codex.mac-cleanup.budget-fixture" else { throw PreviewError.disabled }
        let content = UNMutableNotificationContent()
        content.title = AppStrings.readyAlertTitle
        content.body = AppStrings.qaWatchAlert
        ReadyReviewRoute(id: id).attach(to: content)
        try await UNUserNotificationCenter.current().add(.init(identifier: "fixture-ready-review", content: content, trigger: nil))
    }
    func send(id: String, title: String, body: String, route: StorageAlertRoute?) async throws {
        guard criticalBanner, case .criticalSpace = route,
              Bundle.main.bundleIdentifier == "com.codex.mac-cleanup.budget-fixture" else { throw PreviewError.disabled }
        try await SystemStorageNotificationDelivery().send(id: "fixture-critical-space", title: title, body: body, route: route)
    }
}
#endif
