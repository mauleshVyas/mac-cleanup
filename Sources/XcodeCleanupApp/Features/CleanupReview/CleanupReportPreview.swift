//
//  CleanupReportPreview.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//
#if DEBUG
import Foundation
@testable import XcodeCleanupCore

/// Developer-only UI rehearsal. No production preferences, files, notifications,
/// or cleanup services are used; this entire implementation is absent in Release.
@MainActor
enum CleanupReportPreview {
    static let suite = "com.codex.mac-cleanup.result-preview"
    static func makeModel(mode: String) throws -> CleanupModel {
        guard let defaults = UserDefaults(suiteName: suite) else { throw PreviewError.disabled }
        defaults.removePersistentDomain(forName: suite)
        let service = try PreviewOperations()
        let model = CleanupModel(defaults: defaults, service: service, notificationDelivery: PreviewNotifications(),
                                 loadPersistedData: false, startMonitoring: false,
                                 storage: MenuBarStorage(capacityReader: { (20 * 1024 * 1024 * 1024, 100 * 1024 * 1024 * 1024) }))
        let candidates = try [
            ("cache", AppStrings.cleanupPreviewCache), ("busy", AppStrings.cleanupPreviewLog),
            ("pending", AppStrings.cleanupPreviewPending),
        ].map { id, label in
            try JSONDecoder().decode(CleanupCandidate.self, from: JSONSerialization.data(withJSONObject: [
                "id": id, "label": label, "category": "fixture", "path": "/private/tmp/mac-cleanup-preview/" + id,
                "bytes": 0, "risk": "preserve", "action": "report-only", "reason": AppStrings.cleanupPreviewLabel,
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
        let result = try JSONDecoder().decode(ApplyResult.self, from: JSONSerialization.data(withJSONObject: value))
        let approved = candidates.filter { mode == "stopped" || $0.id == "busy" || mode != "busy" && $0.id == "cache" }
        let report = CleanupRunReport(result: result, approved: approved, warnings: [])
        model.lastCleanupReport = report
        model.lastOutcomeMessage = report.summary
        model.presentedCleanupReport = report
        return model
    }

    static func clearPreferences() { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
}

private enum PreviewError: Error { case disabled }
private struct PreviewOperations: CleanupOperations {
    let session: AuditSession
    init() throws {
        let payload = try JSONDecoder().decode(AuditPayload.self, from: Data(#"{"schema_version":2,"created_at":"fixture","host":"fixture","home":"/private/tmp/mac-cleanup-preview","applications":"/Applications","candidate_bytes":0,"actionable_bytes":0,"bytes_by_risk":{},"candidates":[]}"#.utf8))
        let root = URL(fileURLWithPath: "/private/tmp/mac-cleanup-preview")
        session = AuditSession(payload: payload, directoryURL: root, auditURL: root.appendingPathComponent("audit.json"),
                               reportURL: root.appendingPathComponent("report.md"), freeBytes: 100, totalBytes: 1000)
    }
    func audit(scanRoots: [URL], preferences: CleanupPreferences, requireIdle: Bool,
               progress: @escaping @Sendable (ScanStage) -> Void) async throws -> AuditSession { session }
    func recheck(_ issue: ScanIssue, preferences: CleanupPreferences,
                 progress: @escaping @Sendable (ScanStage) -> Void) async throws -> ScanRecheck { throw PreviewError.disabled }
    func apply(auditSession: AuditSession, selectedIDs: [String], allowIrreversibleSimulatorDeletion: Bool) async throws -> ApplyOutcome { throw PreviewError.disabled }
    func restore(_ item: StagedTrashItem) async throws -> TrashRestoreResult { throw PreviewError.disabled }
    func permanentlyDelete(_ items: [StagedTrashItem]) async throws -> PermanentDeleteResult { throw PreviewError.disabled }
}
private struct PreviewNotifications: StorageNotificationDelivery {
    func isAuthorized() async -> Bool { false }
    func send(id: String, title: String, body: String) async throws { throw PreviewError.disabled }
}
#endif
