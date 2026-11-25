//
//  ProjectBundleFindings.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.
//
import Foundation
import XcodeCleanupCore

struct ProjectBundleFindings {
    enum KeepingKind: String {
        case retained, recent, incomplete, excluded, withinBudget, protected, unverified

        var symbol: String {
            switch self {
            case .retained: "checkmark.shield"
            case .recent: "clock"
            case .incomplete: "hourglass"
            case .excluded: "folder.badge.minus"
            case .withinBudget: "target"
            case .protected: "lock"
            case .unverified: "questionmark.circle"
            }
        }
    }
    struct Kept: Identifiable {
        var id: String { name }
        let name: String
        let reason: String
        let kind: KeepingKind
    }
    let workspace: TestProductWorkspace
    let measuredBytes: UInt64
    let budgetBytes: UInt64
    let eligible: [CleanupCandidate]
    let keeping: [Kept]

    init?(payload: AuditPayload, id: String, preferences: CleanupPreferences) {
        let matches = (payload.testProductWorkspaces ?? []).filter { $0.id == id }
        guard matches.count == 1, let workspace = matches.first,
              let route = BudgetAlertRoute(id), let maximum = workspace.maximumBytes, maximum > 0,
              let measured = workspace.bytes else { return nil }
        let provider = String(route.workspaceID.prefix(while: { $0 != ":" }))
        guard workspace.id == provider + ":" + workspace.name,
              ["mobilebuildmcp": "MobileBuildMCP", "xcodebuildmcp": "XcodeBuildMCP"][provider] == workspace.provider,
              workspace.path == payload.home + "/Library/Developer/" + workspace.provider
                + "/workspaces/" + workspace.name + "/test-products" else { return nil }
        self.workspace = workspace
        measuredBytes = measured
        budgetBytes = maximum
        var kept = (payload.keptTestBundles?[id] ?? [:]).mapValues {
            (AppStrings.bundleKeepingReason($0), KeepingKind(rawValue: $0) ?? .unverified)
        }
        var ready: [CleanupCandidate] = []
        // Legacy IDs contain colons, which can also occur in workspace and file names.
        // The engine accepts IDs, so even a duplicate OUTSIDE this path is ambiguous.
        let idCounts = Dictionary(payload.candidates.map { ($0.id, 1) }, uniquingKeysWith: +)
        for row in payload.candidates {
            guard let path = row.path, path.hasPrefix(workspace.path + "/") else { continue }
            let name = String(path.dropFirst(workspace.path.count + 1))
            guard !name.contains("/"), name.hasSuffix(".xctestproducts"),
                  row.id == provider + ":test-products:" + workspace.name + ":" + name else { continue }
            guard idCounts[row.id] == 1 else { return nil }
            if preferences.excludes(path: path) {
                kept[name] = (AppStrings.bundleKeepingReason("excluded"), .excluded)
            } else if kept[name] == nil, row.isRecommended, measured > maximum {
                ready.append(row)
            } else if kept[name] == nil {
                kept[name] = row.isRecommended ? (AppStrings.bundleKeepingReason("withinBudget"), .withinBudget) : (row.reason, .protected)
            }
        }
        eligible = ready
        keeping = kept.map { Kept(name: $0.key, reason: $0.value.0, kind: $0.value.1) }.sorted { $0.name < $1.name }
    }
}

extension CleanupModel {
    func openBudgetAlert(_ route: BudgetAlertRoute) {
        pendingBudgetRoute = route
        resumeBudgetAlert()
    }

    /// Never replace a confirmation, interrupt a mutation, or clear another selection.
    func resumeBudgetAlert() {
        guard let route = pendingBudgetRoute, !isWorking, !isPresentingPrompt else { return }
        pendingBudgetRoute = nil
        budgetWorkspaceID = route.workspaceID
        destination = .projectBundles
        if !canReuseRecentAudit() { scan() }
    }

    func projectBundleFindings(for id: String) -> ProjectBundleFindings? {
        guard isDiscoveryCurrent, let payload = auditSession?.payload,
              let result = ProjectBundleFindings(payload: payload, id: id, preferences: preferences) else { return nil }
        let policy = preferences.policy(for: id)
        guard policy.maximumBytes == result.workspace.maximumBytes,
              policy.minimumAgeHours == result.workspace.minimumAgeHours,
              policy.keepLatest == result.workspace.keepLatest else { return nil }
        return result
    }

    func reviewProjectBundles(id: String, chosen: Set<String>) {
        guard canStartQuickCleanup, destination == .projectBundles, budgetWorkspaceID == id,
              let url = auditSession?.auditURL, let findings = projectBundleFindings(for: id) else { return }
        let rows = findings.eligible.filter { chosen.contains($0.id) }
        guard rows.count == chosen.count else { return }
        presentedReview = CleanupReview(auditURL: url, candidates: rows, scope: .projectBundles(id))
    }
}
