//
//  BudgetReviewFixture.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.
//
#if DEBUG
import Foundation
import UserNotifications

/// In-memory, nonexistent files for the packaged UI rehearsal and regression tests.
enum BudgetReviewFixture {
    static let id = "mobilebuildmcp:Demo:QA"
    static let name = "Demo:QA"
    static let home = "/private/tmp/mac-cleanup-budget-preview"
    static let maximum = 4 * 1_048_576
    /// Optional interactive smoke test; never send from the installed app's identity.
    static func sendSystemAlertIfRequested() async {
        guard Bundle.main.bundleIdentifier == "com.codex.mac-cleanup.budget-fixture",
              ProcessInfo.processInfo.environment["MAC_CLEANUP_QA_BANNER"] == "1" else { return }
        do {
            let center = UNUserNotificationCenter.current()
            guard try await center.requestAuthorization(options: [.alert]) else {
                NSLog("%@", AppStrings.notificationsDenied)
                return
            }
            try await SystemStorageNotificationDelivery().send(id: "fixture-budget-action",
                title: AppStrings.budgetAlertTitle, body: AppStrings.qaBudgetAlert, route: BudgetAlertRoute(id).map(StorageAlertRoute.budget))
        } catch { NSLog("%@", AppStrings.notificationFailed(error.localizedDescription)) }
    }
    static func data(measured: Int = maximum * 2) throws -> Data {
        let base = home + "/Library/Developer/"
        let providers = ["MobileBuildMCP", "XcodeBuildMCP"]
        let workspaces = providers.map { provider -> [String: Any] in
            ["id": provider.lowercased() + ":" + name, "provider": provider, "name": name,
             "path": base + provider + "/workspaces/" + name + "/test-products", "bytes": measured,
             "keep_latest": 2, "minimum_age_hours": 24, "maximum_bytes": maximum,
             "eligible_bytes": 2 * 1_048_576, "remaining_bytes": measured / 2]
        }
        let candidates = providers.flatMap { provider in
            ["older", "oldest", "busy"].enumerated().map { index, stem -> [String: Any] in
                let file = stem + ".xctestproducts"
                return ["id": provider.lowercased() + ":test-products:" + name + ":" + file,
                        "label": file, "category": provider + " test products",
                        "path": base + provider + "/workspaces/" + name + "/test-products/" + file,
                        "bytes": 1_048_576, "risk": stem == "busy" ? "preserve" : "regenerable",
                        "action": stem == "busy" ? "report-only" : "trash-path",
                        "reason": stem == "busy" ? AppStrings.cleanupPreviewBusy : AppStrings.cleanupPreviewLabel,
                        "regeneration_cost": AppStrings.cleanupPreviewLabel, "evidence": [],
                        "fingerprint": ["device": 1, "uid": 501, "inode": index + 1, "modified_ns": 3, "bytes": 1_048_576]]
            }
        }
        return try JSONSerialization.data(withJSONObject: [
            "schema_version": 2, "created_at": "fixture", "host": "fixture", "home": home, "applications": "/Applications",
            "candidate_bytes": 0, "actionable_bytes": 0, "bytes_by_risk": [:], "test_product_workspaces": workspaces,
            "candidates": candidates, "kept_test_bundles": [id: ["newest.xctestproducts": "retained",
                "unfinished.xctestproducts": "incomplete", "today.xctestproducts": "recent"]],
            "storage_measurements": [], "scan_issues": []
        ])
    }
}
#endif
