//  CleanupModel+Insights.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import Foundation
import XcodeCleanupCore

extension CleanupModel {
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
