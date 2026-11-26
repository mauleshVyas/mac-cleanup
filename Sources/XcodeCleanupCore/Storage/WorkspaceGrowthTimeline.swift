//  WorkspaceGrowthTimeline.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Foundation

/// Observations of one provider's exact test-products directory on one host. An absent
/// measurement is a gap, not a zero reading; this history never establishes cleanup eligibility.
public struct WorkspaceGrowthTimeline: Sendable {
    public struct Point: Identifiable, Equatable, Sendable {
        public let id: String
        public let date: Date
        public let bytes: UInt64?
        public let isPostCleanupBaseline: Bool
    }

    /// Up to eight same-scope observations, oldest first, including gaps.
    public let points: [Point]
    /// May predate the display window, but not an intervening missing measurement.
    public let postCleanupBaseline: Point?

    public init?(workspace: TestProductWorkspace, history: StorageHistory, scope: String, home: String) {
        let bytes = home.utf8
        let parts = bytes.dropFirst().split(separator: 0x2f, omittingEmptySubsequences: false)
        let scopeSuffix = ("|" + home).utf8
        guard bytes.first == 0x2f, !parts.isEmpty, !bytes.contains(0),
              parts.allSatisfy({ !$0.isEmpty && !$0.elementsEqual(".".utf8) && !$0.elementsEqual("..".utf8) }),
              scope.utf8.count > scopeSuffix.count, scope.utf8.suffix(scopeSuffix.count).elementsEqual(scopeSuffix),
              ["MobileBuildMCP", "XcodeBuildMCP"].contains(workspace.provider),
              !workspace.name.isEmpty, workspace.name != ".", workspace.name != "..",
              !workspace.name.utf8.contains(0x2f), workspace.name.rangeOfCharacter(from: .controlCharacters) == nil,
              workspace.id.utf8.elementsEqual((workspace.provider.lowercased() + ":" + workspace.name).utf8),
              workspace.path.utf8.elementsEqual((home + "/Library/Developer/" + workspace.provider
                + "/workspaces/" + workspace.name + "/test-products").utf8) else { return nil }

        let expectedID = "storage:" + workspace.path
        var baseline: Point?
        let observations = history.snapshots.filter { $0.scope.utf8.elementsEqual(scope.utf8) }
            .sorted { ($0.date, $0.id) < ($1.date, $1.id) }.map { snapshot in
                // A second row claiming either the key or the path makes the reading ambiguous.
                let claims = snapshot.measurements.filter { $0.id == expectedID || $0.path == workspace.path }
                let measurement = claims.count == 1 ? claims.first : nil
                let isExact = measurement.map {
                    $0.path.utf8.elementsEqual(workspace.path.utf8) && $0.id.utf8.elementsEqual(expectedID.utf8)
                        && $0.project?.utf8.elementsEqual(workspace.name.utf8) == true
                        && $0.category == workspace.provider + " test products"
                } ?? false
                let marked = isExact && snapshot.postCleanupWorkspacePaths?.contains {
                    $0.utf8.elementsEqual(workspace.path.utf8)
                } == true
                let point = Point(id: snapshot.id, date: snapshot.date, bytes: isExact ? measurement?.bytes : nil,
                                  isPostCleanupBaseline: marked)
                if point.bytes == nil { baseline = nil }
                if marked { baseline = point }
                return point
            }
        points = Array(observations.suffix(8))
        postCleanupBaseline = baseline
    }

    /// Counts measured increases between adjacent displayed scans, never across a gap.
    public var increases: Int {
        zip(points, points.dropFirst()).filter {
            guard let before = $0.0.bytes, let after = $0.1.bytes else { return false }
            return after > before
        }.count
    }

    /// Separate unsigned readings preserve decreases and the full UInt64 range.
    public var latestChange: (previousBytes: UInt64, currentBytes: UInt64)? {
        guard points.count >= 2, let previous = points[points.count - 2].bytes,
              let current = points.last?.bytes else { return nil }
        return (previous, current)
    }
}
