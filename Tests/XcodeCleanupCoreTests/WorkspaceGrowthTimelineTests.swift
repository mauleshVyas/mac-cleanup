//  WorkspaceGrowthTimelineTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Foundation
import Testing
@testable import XcodeCleanupCore

struct WorkspaceGrowthTimelineTests {
    private let home = "/Users/fixture"
    private var scope: String { "mac|" + home }

    @Test
    func growthNeedsAdjacentReadingsAndAConsecutiveMarkedBaseline() throws {
        let project = workspace()
        var history = StorageHistory()
        history.record(scan(1, [row(project, 0)], marked: [project.path]))
        history.record(scan(2, [row(project, 10)]))
        history.record(scan(3, [], marked: [project.path]))
        history.record(scan(4, [row(project, 20)]))
        let interrupted = try #require(timeline(project, history))
        #expect(interrupted.points.map(\.bytes) == [0, 10, nil, 20])
        #expect(interrupted.increases == 1)
        #expect(interrupted.latestChange == nil)
        #expect(interrupted.postCleanupBaseline == nil)
        #expect(!interrupted.points[2].isPostCleanupBaseline)
        history.record(scan(5, [row(project, .max)], marked: [project.path]))
        history.record(scan(6, [row(project, 0)]))
        let continued = try #require(timeline(project, history))
        #expect(continued.increases == 2)
        #expect(continued.latestChange?.previousBytes == .max)
        #expect(continued.latestChange?.currentBytes == 0)
        #expect(continued.postCleanupBaseline?.id == "5")
        #expect(continued.postCleanupBaseline?.bytes == .max)
    }

    @Test
    func onlyExactSameScopeProjectTotalsCountNeverNearbyOrIndependentLocations() throws {
        let project = workspace(name: "A:Project"), other = workspace(name: "A:Project", provider: "XcodeBuildMCP")
        var history = StorageHistory()
        history.record(scan(1, [row(other, 800)], marked: [other.path]))
        history.record(scan(2, [row(project, 999)], scope: "another-host|" + home, marked: [project.path]))
        history.record(scan(3, [row(project, 16, path: project.path + "/child.xctestproducts")]))
        history.record(scan(4, [row(project, 48, projectName: "unrelated")]))
        history.record(scan(5, [row(project, 64, id: "candidate:" + project.path)]))
        history.record(scan(6, [row(project, 80, category: "XcodeBuildMCP DerivedData")]))
        history.record(scan(7, [row(project, 1), row(other, 900)], marked: [other.path]))
        let value = try #require(timeline(project, history))
        #expect(value.points.map(\.id) == ["1", "3", "4", "5", "6", "7"])
        #expect(value.points.map(\.bytes) == [nil, nil, nil, nil, nil, 1])
        #expect(value.increases == 0)
        #expect(value.postCleanupBaseline == nil)
        let otherTimeline = try #require(timeline(other, history))
        #expect(otherTimeline.points.last?.bytes == 900)
        #expect(otherTimeline.postCleanupBaseline?.id == "7")
    }

    @Test
    func rawDuplicateClaimsAreGapsNotFirstWinsOrSummed() throws {
        let project = workspace()
        var history = StorageHistory()
        history.record(scan(1, [row(project, 7)], marked: [project.path]))
        // Previously persisted/externally decoded snapshots may bypass the normal initializer.
        let valid = scan(2, [row(project, 8)], marked: [project.path])
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(valid)) as? [String: Any])
        json["measurements"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode([row(project, 2), row(project, 8)]))
        history.record(try JSONDecoder().decode(StorageSnapshot.self, from: JSONSerialization.data(withJSONObject: json)))
        let value = try #require(timeline(project, history))
        #expect(value.points.map(\.bytes) == [7, nil])
        #expect(value.postCleanupBaseline == nil)
        #expect(value.latestChange == nil)
        history.record(scan(3, [row(project, 10), row(project, 11)], marked: [project.path]))
        let normalized = try #require(timeline(project, history))
        #expect(normalized.points.map(\.bytes) == [7, nil, nil])
        #expect(normalized.postCleanupBaseline == nil)
    }

    @Test
    func windowIsBoundedWithoutForgettingAStillValidMeasuredBaseline() throws {
        let project = workspace()
        var history = StorageHistory()
        for day in (1...10).reversed() {
            history.record(scan(day, [row(project, UInt64(day))], marked: day <= 2 ? [project.path] : nil))
        }
        let value = try #require(timeline(project, history))
        #expect(value.points.map(\.id) == (3...10).map(String.init))
        #expect(value.increases == 7)
        #expect(value.postCleanupBaseline?.id == "2")
    }

    @Test
    func arbitraryPathsUnsafeNamesAndProviderAliasesCannotBecomeTimelines() throws {
        let history = StorageHistory()
        let projects = [
            workspace(provider: "AnotherProvider"), workspace(id: "xcodebuildmcp:Demo"),
            workspace(path: "/Users/another/Library/Developer/MobileBuildMCP/workspaces/Demo/test-products"),
            workspace(name: "../Demo"), workspace(name: "."), workspace(name: "A/B"), workspace(name: "A\nB")
        ]
        for project in projects { #expect(timeline(project, history) == nil) }
        #expect(WorkspaceGrowthTimeline(workspace: workspace(), history: history, scope: "mac|/Users/elsewhere", home: home) == nil)
        let noReadings = try #require(timeline(workspace(), history))
        #expect(noReadings.points.isEmpty)
        #expect(noReadings.latestChange == nil)
    }

    private func workspace(name: String = "Demo", provider: String = "MobileBuildMCP", id: String? = nil,
                           path: String? = nil) -> TestProductWorkspace {
        TestProductWorkspace(id: id ?? provider.lowercased() + ":" + name, provider: provider, name: name,
                             path: path ?? home + "/Library/Developer/" + provider + "/workspaces/" + name + "/test-products",
                             bytes: 987, keepLatest: 1, minimumAgeHours: 24, maximumBytes: nil, eligibleBytes: 0, remainingBytes: nil)
    }

    private func row(_ workspace: TestProductWorkspace, _ bytes: UInt64, path: String? = nil,
                     id: String? = nil, projectName: String? = nil, category: String? = nil) -> StorageMeasurement {
        let path = path ?? workspace.path
        return StorageMeasurement(id: id ?? "storage:" + path, label: workspace.name,
                                  category: category ?? workspace.provider + " test products",
                                  project: projectName ?? workspace.name, path: path, bytes: bytes)
    }

    private func scan(_ index: Int, _ rows: [StorageMeasurement], scope: String? = nil, marked: Set<String>? = nil) -> StorageSnapshot {
        StorageSnapshot(id: String(index), date: Date(timeIntervalSince1970: Double(index)), scope: scope ?? self.scope,
                        measurements: rows, postCleanupWorkspacePaths: marked)
    }

    private func timeline(_ project: TestProductWorkspace, _ history: StorageHistory) -> WorkspaceGrowthTimeline? {
        WorkspaceGrowthTimeline(workspace: project, history: history, scope: scope, home: home)
    }
}
