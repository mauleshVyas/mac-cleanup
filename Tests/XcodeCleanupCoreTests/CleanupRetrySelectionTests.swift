//  CleanupRetrySelectionTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Testing
@testable import XcodeCleanupCore

struct CleanupRetrySelectionTests {
    @Test
    func onlyExplicitlyUnattemptedUnambiguousItemsSurviveInApprovalOrder() throws {
        let first = candidate("first"), second = candidate("second"), duplicate = candidate("ambiguous")
        let approved = [first, candidate("moved"), candidate("busy"), second, candidate("omitted"),
                        candidate("unknown-result"), duplicate, duplicate, candidate("repeated")]
        let outcome = receipt(applied: [
            AppliedItem(id: "unknown-result", result: "unknown-status", path: nil),
            AppliedItem(id: "moved", result: "moved-to-trash", path: nil)
        ], skipped: ["busy"], pending: ["second", "moved", "repeated", "busy", "unknown-result", "first", "ambiguous", "repeated"])
        let selection = try #require(CleanupRetrySelection(approved: approved, result: outcome))
        #expect(selection.candidates == [first, second])
        let relabeled = candidate("second", label: "Fresh display text")
        #expect(selection.unchanged(in: [relabeled, candidate("new"), first]) == [first, relabeled])
    }

    @Test
    func incompleteOrIrreversibleCandidatesAreNeverCarriedIntoAnotherReview() {
        let ineligible = [
            candidate("irreversible", action: "simctl-runtime-delete"),
            candidate("device", action: "simctl-delete-device"),
            candidate("review-first", risk: .destructive), candidate("protected", risk: .preserve),
            candidate("report", action: "report-only"), candidate("no-fingerprint", fingerprint: nil),
            candidate("no-owner", fingerprint: identity(owner: nil)),
            candidate("no-inode", fingerprint: identity(inode: 0)),
            candidate("relative", path: "not/absolute"), candidate("traversal", path: "/Fixture/../outside"),
            candidate("ambiguous-a", path: "/same/path"), candidate("ambiguous-b", path: "/same/path")
        ]
        #expect(CleanupRetrySelection(approved: ineligible, result: receipt(pending: ineligible.map(\.id))) == nil)
    }

    @Test
    func completedUnknownOrInconsistentOutcomesNeverInferRetryFromSubtraction() {
        let approved = [candidate("a")]
        let applied = AppliedItem(id: "a", result: "moved-to-trash", path: nil)
        let outcomes = [
            receipt(pending: nil), receipt(pending: []),
            receipt(pending: ["a"], failure: nil), receipt(pending: ["a"], failure: " "),
            receipt(applied: [applied], pending: ["a"]), receipt(skipped: ["a"], pending: ["a"]),
            receipt(pending: ["a", "foreign"]), receipt(skipped: ["foreign"], pending: ["a"])
        ]
        for outcome in outcomes {
            #expect(CleanupRetrySelection(approved: approved, result: outcome) == nil)
        }
    }

    @Test
    func freshScanDropsAnyChangedSafetyFieldEvenWhenAnOldIDIsReused() throws {
        let old = candidate("same-id")
        let selection = try #require(CleanupRetrySelection(approved: [old], result: receipt(pending: [old.id])))
        let changed = [
            candidate(old.id, path: "/Fixture/replacement"), candidate(old.id, category: "Another category"),
            candidate(old.id, bytes: 513), candidate(old.id, risk: .preserve), candidate(old.id, risk: .destructive),
            candidate(old.id, action: "simctl-delete-device"), candidate(old.id, action: "report-only"),
            candidate(old.id, fingerprint: identity(device: 2)), candidate(old.id, fingerprint: identity(inode: 3)),
            candidate(old.id, fingerprint: identity(owner: 8)), candidate(old.id, fingerprint: identity(modified: 20)),
            candidate(old.id, fingerprint: identity(bytes: 8)), candidate(old.id, fingerprint: nil)
        ]
        for replacement in changed {
            #expect(selection.unchanged(in: [replacement]).isEmpty)
        }
        #expect(selection.unchanged(in: []).isEmpty)
        #expect(selection.unchanged(in: [old, old]).isEmpty)
        #expect(selection.unchanged(in: [candidate("not-approved", path: old.path), old]).isEmpty)
    }

    private func candidate(
        _ id: String, label: String? = nil, path: String? = nil, category: String = "Build data",
        bytes: UInt64 = 512, risk: CandidateRisk = .regenerable, action: String = "trash-path",
        fingerprint: CandidateFingerprint? = identity()
    ) -> CleanupCandidate {
        CleanupCandidate(id: id, category: category, label: label ?? id, path: path ?? "/Fixture/\(id)",
                         bytes: bytes, risk: risk, action: action, reason: "", evidence: [], regenerationCost: "",
                         identifier: nil, deviceSet: nil, fingerprint: fingerprint)
    }

    private func receipt(
        applied: [AppliedItem] = [], skipped: [String] = [], pending: [String]?, failure: String? = "Stopped"
    ) -> ApplyResult {
        ApplyResult(appliedAt: "fixture", results: applied, freeBytesBefore: nil, freeBytesAfter: nil,
                    immediateReclaimedBytes: nil, note: "", failure: failure,
                    skipped: skipped.map { SkippedCleanupItem(id: $0, label: $0, path: nil, reason: "Busy") },
                    notAttemptedIDs: pending)
    }
}

private func identity(device: UInt64 = 1, inode: UInt64 = 2, owner: UInt32? = 7,
                      modified: UInt64 = 19, bytes: UInt64 = 7) -> CandidateFingerprint {
    // A file's allocated review size may differ from the fingerprint's logical length.
    CandidateFingerprint(device: device, inode: inode, owner: owner, modifiedNanoseconds: modified, bytes: bytes)
}
