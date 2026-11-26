//  SystemDataBreakdown.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Foundation

/// A read-only view of complete readings from one audit, not macOS's System Data accounting.
/// Even disjoint paths may share APFS blocks, so there is deliberately no total or reclaimable size.
public struct SystemDataBreakdown: Sendable {
    public let ranked: [StorageMeasurement]
    /// Display text only, never a URL to open or an action to perform.
    public let unmeasured: [String]

    public init(payload: AuditPayload) {
        let readings = (payload.storageMeasurements ?? []) + (payload.inspectionMeasurements ?? [])
        let rows = readings.map { (item: $0, claim: AuditPathClaim($0.path)) }
        let idCounts = Dictionary(readings.map { ($0.id, 1) }, uniquingKeysWith: +)
        let pathCounts = Dictionary(rows.compactMap { $0.claim.map { ($0.key, 1) } }, uniquingKeysWith: +)
        var unknown: Set<String> = []
        var withheldKeys: Set<String> = []
        func recordGap(path: String?, label: String) {
            if let path, let claim = AuditPathClaim(path) {
                // A reading for the same scope or an enclosing directory cannot erase a known read failure.
                withheldKeys.insert(claim.key)
                withheldKeys.formUnion(claim.parents)
                if claim.isCanonical { unknown.insert(path); return }
            }
            if Self.validText(label) { unknown.insert(label) }
        }

        // Whether a safe-to-rebuild item is open is a cleanup concern, not a measurement failure.
        for issue in payload.scanIssues ?? [] where issue.kind == "measurement" || issue.group == "access" {
            recordGap(path: issue.path, label: issue.source)
        }
        for workspace in payload.testProductWorkspaces ?? [] where workspace.bytes == nil {
            recordGap(path: workspace.path, label: workspace.name)
        }

        var verified: [(StorageMeasurement, AuditPathClaim)] = []
        for (item, claim) in rows {
            guard payload.schemaVersion == 2, let claim, claim.isCanonical,
                  item.id.utf8.elementsEqual(("storage:" + item.path).utf8),
                  Self.validText(item.label), Self.validText(item.category),
                  idCounts[item.id] == 1, pathCounts[claim.key] == 1 else {
                recordGap(path: item.path, label: item.label)
                continue
            }
            verified.append((item, claim))
        }

        // Take the broadest complete reading, not the first by size. A known-good child
        // may still be ranked separately when an incomplete parent had to be withheld.
        var coveredKeys: Set<String> = []
        var included: [StorageMeasurement] = []
        for (item, claim) in verified.sorted(by: { ($0.1.parents.count, $0.0.path) < ($1.1.parents.count, $1.0.path) }) {
            if withheldKeys.contains(claim.key) { unknown.insert(item.path); continue }
            guard !claim.parents.contains(where: coveredKeys.contains) else { continue }
            coveredKeys.insert(claim.key)
            included.append(item)
        }

        func listIfUncovered(path: String?, label: String) {
            if let path, let claim = AuditPathClaim(path), claim.isCanonical {
                if !coveredKeys.contains(claim.key), !claim.parents.contains(where: coveredKeys.contains) { unknown.insert(path) }
            } else if Self.validText(label) {
                unknown.insert(label)
            }
        }
        for candidate in payload.candidates where candidate.area == .systemData {
            listIfUncovered(path: candidate.path, label: candidate.label)
        }
        for workspace in payload.testProductWorkspaces ?? [] {
            listIfUncovered(path: workspace.path, label: workspace.name)
        }
        ranked = included.sorted { $0.bytes == $1.bytes ? $0.path < $1.path : $0.bytes > $1.bytes }
        unmeasured = unknown.sorted()
    }

    private static func validText(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.rangeOfCharacter(from: .controlCharacters) == nil
    }
}
