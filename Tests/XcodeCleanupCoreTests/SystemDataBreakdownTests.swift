//  SystemDataBreakdownTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Testing
@testable import XcodeCleanupCore

struct SystemDataBreakdownTests {
    @Test func ranksDisjointMeasuredScopesWithoutComputingATotal() {
        let parent = reading("/Fixture/MCP", 6), nested = reading("/Fixture/MCP/X", 5)
        let sibling = reading("/Fixture/MCP2", .max), empty = reading("/Fixture/Empty", 0)
        let other = reading("/Fixture/Tie", 6)
        let result = SystemDataBreakdown(payload: payload([nested, sibling, parent], inspection: [other, empty]))
        #expect(result.ranked == [sibling, parent, other, empty])
        #expect(result.unmeasured.isEmpty)
    }

    @Test func inventoryAndWorkspaceEstimatesNeverBecomeReadings() {
        let protected = candidate("personal:mail", path: "/Fixture/Mail", bytes: .max)
        let noPath = candidate("app-support:unknown", path: nil, bytes: 0)
        let cache = candidate("cache:ignored", path: "/Elsewhere", bytes: 999)
        let parent = reading("/Fixture/Support", 3)
        let covered = candidate("app-support:covered", path: "/Fixture/Support/Subfolder", bytes: 400)
        let result = SystemDataBreakdown(payload: payload([parent], candidates: [protected, noPath, cache, covered],
            workspaces: [workspace("/Workspace/Unknown", nil), workspace("/Workspace/NoReading", 100)]))
        #expect(result.ranked == [parent])
        #expect(result.unmeasured == ["/Fixture/Mail", "/Workspace/NoReading", "/Workspace/Unknown", "app-support:unknown"])
    }

    @Test func onlyReadFailuresInvalidateEnclosingMeasurementsAndNotIndependentChildren() {
        let parent = reading("/Fixture/Logs", 99), child = reading("/Fixture/Logs/Readable", 2)
        let failed = reading("/Fixture/Logs/Restricted", 17), busy = reading("/Fixture/Busy", 36)
        let issues = [issue("measurement", path: failed.path), issue("open-path", path: busy.path)]
        let result = SystemDataBreakdown(payload: payload([failed, child, parent, busy], issues: issues))
        #expect(result.ranked == [busy, child])
        #expect(result.unmeasured == [parent.path, failed.path])
    }

    @Test func duplicateIDsAndAliasesEvenFromInspectionCannotBeRanked() {
        let a = reading("/Fixture/A", 10), b = reading("/Fixture/B", 20)
        let sharesID = reading("/Fixture/Other", 4, id: a.id)
        let alias = reading("/fixture/x/../B", 9, label: "Other spelling")
        let result = SystemDataBreakdown(payload: payload([a, b], inspection: [sharesID, alias]))
        #expect(result.ranked.isEmpty)
        #expect(result.unmeasured == [a.path, b.path, sharesID.path, "Other spelling"])
    }

    @Test(arguments: ["/", "/Fixture//X", "/Fixture/../X", "relative", "/bad\0path"])
    func malformedPathsAreOnlyDisplayableLabels(_ path: String) {
        let result = SystemDataBreakdown(payload: payload([reading(path, 500, label: "Unknown fixture")]))
        #expect(result.ranked.isEmpty)
        #expect(result.unmeasured == ["Unknown fixture"])
    }

    @Test func rankingRequiresExactPathIDAndNonemptyMetadata() {
        let aliasedID = reading("/Fixture/é", 5, id: "storage:/Fixture/e\u{301}")
        let blank = reading("/Fixture/Blank", 100, label: "  ")
        let denied = reading("/Fixture/Workspace", 100)
        let result = SystemDataBreakdown(payload: payload([aliasedID, blank, denied], workspaces: [workspace(denied.path, nil)]))
        #expect(result.ranked.isEmpty)
        #expect(Set(result.unmeasured) == [aliasedID.path, blank.path, denied.path])
    }

    private func payload(_ readings: [StorageMeasurement], inspection: [StorageMeasurement] = [],
                         candidates: [CleanupCandidate] = [], workspaces: [TestProductWorkspace] = [],
                         issues: [ScanIssue] = []) -> AuditPayload {
        var audit = AuditPayload(schemaVersion: 2, createdAt: "fixture", host: "Mac", home: "/Fixture", applications: "/Apps",
                                 candidateBytes: 0, actionableBytes: 0, bytesByRisk: [:], candidates: candidates,
                                 storageMeasurements: readings, testProductWorkspaces: workspaces, keptTestBundles: nil,
                                 measurementWarnings: nil, scanIssues: issues)
        audit.inspectionMeasurements = inspection
        return audit
    }

    private func reading(_ path: String, _ bytes: UInt64, id: String? = nil, label: String = "Fixture") -> StorageMeasurement {
        StorageMeasurement(id: id ?? "storage:" + path, label: label, category: "Fixture", path: path, bytes: bytes)
    }

    private func candidate(_ id: String, path: String?, bytes: UInt64) -> CleanupCandidate {
        CleanupCandidate(id: id, category: "Fixture", label: id, path: path, bytes: bytes, risk: .preserve, action: "report-only",
                         reason: "", evidence: [], regenerationCost: "", identifier: nil, deviceSet: nil, fingerprint: nil)
    }

    private func workspace(_ path: String, _ bytes: UInt64?) -> TestProductWorkspace {
        TestProductWorkspace(id: path, provider: "Fixture", name: path, path: path, bytes: bytes, keepLatest: 2,
                             minimumAgeHours: 24, maximumBytes: nil, eligibleBytes: 0, remainingBytes: nil)
    }

    private func issue(_ kind: String, path: String) -> ScanIssue {
        ScanIssue(id: kind, kind: kind, group: kind == "measurement" ? "access" : "paths", source: "fixture",
                  path: path, detail: "", candidateID: nil, workspaceID: nil)
    }
}
