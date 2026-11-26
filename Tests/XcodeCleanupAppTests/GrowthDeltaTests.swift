//
//  GrowthDeltaTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.
//
import Foundation
import Testing
@testable import XcodeCleanupApp
import XcodeCleanupCore

struct GrowthDeltaTests {
    @Test func usesOneScaleForBothDirectionsAndExcludesNewItems() throws {
        let before = snapshot("before", sizes: ["growth": 20, "shrink": 100, "steady": 200])
        let after = snapshot("after", sizes: ["growth": 220, "shrink": 50, "steady": 200, "new": .max])
        let compare = StorageComparison(current: after, baseline: before)
        let scale = GrowthDeltaScale(rows: compare.locations)
        let rows = Dictionary(uniqueKeysWithValues: compare.locations.map { ($0.id, $0) })
        let growth = try #require(rows["growth"])
        let shrink = try #require(rows["shrink"])
        let steady = try #require(rows["steady"])
        let new = try #require(rows["new"])
        #expect(scale.maximum == 200)
        #expect(scale.fraction(for: growth) == 1)
        #expect(scale.fraction(for: shrink) == -0.25)
        #expect(scale.fraction(for: steady) == 0)
        #expect(scale.fraction(for: new) == nil)
    }

    @Test func noDeltaDrawsNoComparisonAndNoOwnersIsNotNoMatches() throws {
        let before = snapshot("before", sizes: ["cache": 10])
        let after = snapshot("after", sizes: ["cache": 10])
        let compare = StorageComparison(current: after, baseline: before)
        let scale = GrowthDeltaScale(rows: compare.locations)
        let row = try #require(compare.locations.first)
        #expect(scale.maximum == 0)
        #expect(scale.fraction(for: row) == nil)
        #expect(compare.matchedCount == 1)
        #expect(compare.projects.isEmpty)
        #expect(GrowthGrouping.projects.emptyMessage(current: after, comparison: compare) == AppStrings.growthNoMatchedProjects)
    }

    private func snapshot(_ id: String, sizes: [String: UInt64]) -> StorageSnapshot {
        StorageSnapshot(id: id, date: .distantPast, scope: "fixture", measurements: sizes.map { name, bytes in
            StorageMeasurement(id: name, label: name, category: "test", path: "/fixture/\(name)", bytes: bytes)
        })
    }
}
