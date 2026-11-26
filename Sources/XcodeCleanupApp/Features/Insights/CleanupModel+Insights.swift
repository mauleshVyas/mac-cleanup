//  CleanupModel+Insights.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import Foundation
import XcodeCleanupCore

extension CleanupModel {
    /// Budgeted spaces use their existing checklist. Unbudgeted reviews contain only exact direct
    /// bundle children, never a similarly named workspace, a parent directory or a global selection.
    func scopedTestBundles(_ id: String) -> [CleanupCandidate] {
        guard isDiscoveryCurrent, let payload = auditSession?.payload, BudgetAlertRoute(id) != nil,
              let spaces = payload.testProductWorkspaces?.filter({ $0.id == id }), spaces.count == 1,
              let space = spaces.first else { return [] }
        if space.maximumBytes != nil || preferences.policy(for: id).maximumBytes != nil {
            return projectBundleFindings(for: id)?.eligible ?? []
        }
        let provider = space.provider.lowercased()
        let prefix = provider + ":test-products:" + space.name + ":"
        guard ["mobilebuildmcp": "MobileBuildMCP", "xcodebuildmcp": "XcodeBuildMCP"][provider] == space.provider,
              id == provider + ":" + space.name,
              space.path == payload.home + "/Library/Developer/" + space.provider + "/workspaces/" + space.name + "/test-products"
        else { return [] }
        let counts = Dictionary(grouping: payload.candidates, by: \.id)
        let pathCounts = Dictionary(grouping: payload.candidates, by: \.path)
        return payload.candidates.filter { item in
            guard item.isRecommended, counts[item.id]?.count == 1, pathCounts[item.path]?.count == 1,
                  let path = item.path, !preferences.excludes(path: path), path.hasPrefix(space.path + "/") else { return false }
            let file = String(path.dropFirst(space.path.count + 1))
            return file.hasSuffix(".xctestproducts") && !file.contains("/") && item.id == prefix + file
        }
    }

    func reviewGrowthWorkspace(_ space: TestProductWorkspace) {
        guard canStartQuickCleanup, isDiscoveryCurrent, let audit = auditSession,
              audit.payload.testProductWorkspaces?.filter({ $0.id == space.id }) == [space] else { return }
        if space.maximumBytes != nil, let route = BudgetAlertRoute(space.id) { openBudgetAlert(route); return }
        presentedReview = CleanupReview(auditURL: audit.auditURL, candidates: scopedTestBundles(space.id),
                                        scope: .projectBundles(space.id))
    }

    static func movedWorkspacePaths(in payload: AuditPayload, reviewed: [CleanupCandidate], result: ApplyResult) -> Set<String> {
        let reviewedIDs = Dictionary(grouping: reviewed, by: \.id)
        let outcomes = Dictionary(grouping: result.results, by: \.id)
        let moved = outcomes.compactMap { id, rows -> CleanupCandidate? in
            guard rows.count == 1, rows.first?.result == "moved-to-trash", rows.first?.path != nil,
                  let matches = reviewedIDs[id], matches.count == 1 else { return nil }
            return matches.first
        }
        return Set((payload.testProductWorkspaces ?? []).compactMap { workspace in
            let provider = workspace.provider.lowercased()
            guard ["mobilebuildmcp": "MobileBuildMCP", "xcodebuildmcp": "XcodeBuildMCP"][provider] == workspace.provider,
                  BudgetAlertRoute(workspace.id) != nil, workspace.id == provider + ":" + workspace.name,
                  workspace.path == payload.home + "/Library/Developer/" + workspace.provider + "/workspaces/" + workspace.name + "/test-products"
            else { return nil }
            let key = provider + ":test-products:" + workspace.name
            return moved.contains { row in
                guard let path = row.path, row.isRecommended else { return false }
                if path == workspace.path { return row.id == key }
                guard path.hasPrefix(workspace.path + "/") else { return false }
                let name = String(path.dropFirst(workspace.path.count + 1))
                return !name.contains("/") && name.hasSuffix(".xctestproducts") && row.id == key + ":" + name
            } ? workspace.path : nil
        })
    }

    var latestSnapshot: StorageSnapshot? {
        guard let payload = auditSession?.payload else { return history.snapshots.last }
        return history.snapshots.last { $0.scope == payload.host + "|" + payload.home }
    }

    var comparisonBaselines: [StorageSnapshot] {
        guard let latestSnapshot else { return [] }
        return history.snapshots.reversed().filter { $0.scope == latestSnapshot.scope && $0.id != latestSnapshot.id && $0.date <= latestSnapshot.date }
    }

    var growthComparison: StorageComparison? {
        guard let latestSnapshot else { return nil }
        let baseline = comparisonBaselines.first { $0.id == growthBaselineID } ?? comparisonBaselines.first
        return StorageComparison(current: latestSnapshot, baseline: baseline)
    }

    var comparisonBaseline: StorageSnapshot? {
        comparisonBaselines.first { $0.id == growthBaselineID } ?? comparisonBaselines.first
    }
}
