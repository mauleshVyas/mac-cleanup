//
//  MenuPopoverSummary.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.
//

import Foundation
import XcodeCleanupCore

enum MenuPopoverScanState: Equatable {
    static let freshnessSeconds = 120
    case missing, stale, busy, empty, ready(bytes: UInt64)

    enum Action: Equatable { case scan, review }

    var action: Action? {
        switch self {
        case .busy: nil
        case .ready: .review
        case .empty, .missing, .stale: .scan
        }
    }
}

enum MenuPopoverGrowth: Equatable {
    case needsBaseline, noMatches, noIncrease
    case increase(StorageChange, since: Date)
}

extension CleanupModel {
    /// The persisted last-success date is for display only, never cleanup authority.
    var menuLastAcceptedScanDate: Date? { scanCompletedAt ?? schedule.lastSuccess }

    func menuPopoverScanState(at now: Date) -> MenuPopoverScanState {
        guard !isWorking else { return .busy }
        guard auditSession != nil, scanCompletedAt != nil else { return .missing }
        guard canReuseRecentAudit(at: now) else { return .stale }
        guard candidates.contains(where: \.isRecommended) else { return .empty }
        return .ready(bytes: recommendedBytes)
    }

    /// Return true only for a handoff to the app's reviewed Quick Cleanup flow.
    /// A stale click cannot silently open a review or upgrade a scan to cleanup.
    func performMenuPopoverAction(_ action: MenuPopoverScanState.Action, now: Date = .now) -> Bool {
        guard !isWorking, !isPresentingPrompt, !savedPreferencesUnreadable,
              preferences.invalidProjectPolicyIDs.isEmpty else { return false }
        switch action {
        case .scan:
            scanPreservingSelection()
            return false
        case .review:
            guard canStartQuickCleanup, case .ready = menuPopoverScanState(at: now) else { return false }
            requestQuickCleanup(scanIfNeeded: false)
            return presentedReview != nil
        }
    }

    /// Use accepted history only. The baseline picker in What Grew is independent.
    var menuPopoverGrowth: MenuPopoverGrowth {
        guard let latestSnapshot else { return .needsBaseline }
        if let auditSession, latestSnapshot.id != auditSession.directoryURL.lastPathComponent {
            // This accepted audit had no storage measurements; don't present an older increase as its result.
            return .noMatches
        }
        guard !latestSnapshot.measurements.isEmpty else { return .noMatches }
        let baselines = comparisonBaselines
        guard !baselines.isEmpty else { return .needsBaseline }
        for baseline in baselines {
            let comparison = StorageComparison(current: latestSnapshot, baseline: baseline)
            guard comparison.matchedCount > 0 else { continue }
            guard let increase = comparison.locations.first(where: \.increased) else { return .noIncrease }
            return .increase(increase, since: baseline.date)
        }
        return .noMatches
    }
}
