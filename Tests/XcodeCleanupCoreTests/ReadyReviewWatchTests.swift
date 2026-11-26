//  ReadyReviewWatchTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Foundation
import Testing
@testable import XcodeCleanupCore

struct ReadyReviewWatchTests {
    private let then = Date(timeIntervalSinceReferenceDate: 4_000_000)
    private let arguments = ["--test-products-keep-latest", "2", "--test-products-min-age-hours", "24"]

    @Test func roundTripReturnsOnlyTheFreshRowAndIgnoresDisplayChanges() throws {
        let initial = row(), fresh = row(label: "New label"), bystander = row(id: "other", path: "/Elsewhere", fp: fp(inode: 9))
        let watch = try #require(ReadyReviewWatch(candidate: initial, audit: audit([initial]), discoveryScope: arguments, now: then))
        let decoded = try JSONDecoder().decode(ReadyReviewWatch.self, from: JSONEncoder().encode(watch))
        #expect(decoded == watch)
        #expect(watch.candidateID == initial.id)
        #expect(watch.path == initial.path)
        #expect(decoded.matchingCandidate(in: audit([bystander, fresh]), discoveryScope: arguments, now: then) == fresh)
    }

    @Test(arguments: [(-1, true), (0, false), (604_799, false), (604_800, true), (604_801, true)])
    func expiresAtSevenDaysOrOnClockRollback(seconds: Int, expired: Bool) throws {
        let initial = row(), payload = audit([initial])
        let watch = try #require(ReadyReviewWatch(candidate: initial, audit: payload, discoveryScope: arguments, now: then))
        let now = then.addingTimeInterval(TimeInterval(seconds))
        #expect(watch.isExpired(at: now) == expired)
        #expect((watch.matchingCandidate(in: payload, discoveryScope: arguments, now: now) == nil) == expired)
    }

    @Test func rejectsIncompleteOrUnconfirmedRowsOnBothAudits() throws {
        let initial = row(), watch = try #require(ReadyReviewWatch(candidate: initial, audit: audit([initial]), discoveryScope: arguments, now: then))
        let invalid = [row(id: ""), row(category: " "), row(risk: .preserve), row(risk: .destructive),
                       row(action: "report-only"), row(action: "simctl-runtime-delete"), row(identifier: "device"),
                       row(deviceSet: "previews"), row(fp: nil), row(fp: fp(owner: nil)), row(fp: fp(inode: 0))]
        for candidate in invalid {
            #expect(ReadyReviewWatch(candidate: candidate, audit: audit([candidate]), discoveryScope: arguments, now: then) == nil)
            #expect(watch.matchingCandidate(in: audit([candidate]), discoveryScope: arguments, now: then) == nil)
        }
        #expect(ReadyReviewWatch(candidate: initial, audit: audit([]), discoveryScope: arguments, now: then) == nil)
        #expect(watch.matchingCandidate(in: audit([]), discoveryScope: arguments, now: then) == nil)
    }

    @Test(arguments: ["/", "relative", "/A/../B", "/A/./B", "/A//B", "/A/B/", "/bad\0path"])
    func refusesNoncanonicalAbsoluteIdentities(path: String) {
        let candidate = row(path: path)
        #expect(ReadyReviewWatch(candidate: candidate, audit: audit([candidate]), discoveryScope: arguments, now: then) == nil)
    }

    @Test func cannotSubstituteAnIDPathOrFingerprintWithTheSameLabel() throws {
        let initial = row(path: "/Fixture/é"), watch = try #require(ReadyReviewWatch(
            candidate: initial, audit: audit([initial]), discoveryScope: arguments, now: then))
        let base = try #require(initial.path)
        let changed = [row(id: "different", path: base), row(path: "/Fixture/e\u{301}"), row(path: "/Elsewhere"),
                       row(path: base, category: "other"), row(path: base, bytes: 1),
                       row(path: base, fp: fp(device: 10)), row(path: base, fp: fp(inode: 12)),
                       row(path: base, fp: fp(owner: 11)), row(path: base, fp: fp(modified: 13)),
                       row(path: base, fp: fp(bytes: 14))]
        for replacement in changed {
            #expect(watch.matchingCandidate(in: audit([replacement]), discoveryScope: arguments, now: then) == nil)
            #expect(ReadyReviewWatch(candidate: initial, audit: audit([replacement]), discoveryScope: arguments, now: then) == nil)
        }
    }

    @Test func duplicateIDsPathAliasesInodesAndOverlappingRowsAreAmbiguousEvenWhenProtected() throws {
        let initial = row(), watch = try #require(ReadyReviewWatch(candidate: initial, audit: audit([initial]), discoveryScope: arguments, now: then))
        let ambiguous = [initial, row(path: "/Elsewhere"), row(id: "alias", path: "/Fixture/ITEM", risk: .preserve, fp: nil),
                         row(id: "alias", path: "/Fixture/X/../item", fp: nil), row(id: "hardlink", path: "/Hardlink"),
                         row(id: "parent", path: "/Fixture", fp: nil), row(id: "child", path: "/Fixture/item/child", fp: nil)]
        for conflict in ambiguous {
            let payload = audit([conflict, initial])
            #expect(ReadyReviewWatch(candidate: initial, audit: payload, discoveryScope: arguments, now: then) == nil)
            #expect(watch.matchingCandidate(in: payload, discoveryScope: arguments, now: then) == nil)
        }
    }

    @Test func hostHomeApplicationsOrDiscoveryRulesCannotChange() throws {
        let initial = row(), original = audit([initial])
        let watch = try #require(ReadyReviewWatch(candidate: initial, audit: original, discoveryScope: arguments, now: then))
        for changed in [audit([initial], host: "other"), audit([initial], home: "/Other"), audit([initial], apps: "/Other"),
                        audit([initial], version: 3)] {
            #expect(watch.matchingCandidate(in: changed, discoveryScope: arguments, now: then) == nil)
        }
        for args in [arguments + ["--exclude-path", "/Fixture"], ["--test-products-keep-latest", "1"], []] {
            #expect(watch.matchingCandidate(in: original, discoveryScope: args, now: then) == nil)
        }
        #expect(ReadyReviewWatch(candidate: initial, audit: original, discoveryScope: [], now: then) == nil)
        #expect(ReadyReviewWatch(candidate: initial, audit: audit([initial], host: " "), discoveryScope: arguments, now: then) == nil)
        #expect(ReadyReviewWatch(candidate: initial, audit: audit([initial], home: "/Users/../Other"), discoveryScope: arguments, now: then) == nil)
    }

    @Test func contradictoryDiagnosticForThisRowNeverMakesItReady() throws {
        let initial = row(), watch = try #require(ReadyReviewWatch(candidate: initial, audit: audit([initial]), discoveryScope: arguments, now: then))
        let issue = ScanIssue(id: "open", kind: "open-path", group: "paths", source: "fixture", path: initial.path,
                              detail: "Busy", candidateID: initial.id, workspaceID: nil)
        let conflicting = audit([initial], issues: [issue])
        #expect(ReadyReviewWatch(candidate: initial, audit: conflicting, discoveryScope: arguments, now: then) == nil)
        #expect(watch.matchingCandidate(in: conflicting, discoveryScope: arguments, now: then) == nil)
    }

    @Test func malformedPersistedEvidenceIsNotAWatch() throws {
        let initial = row(), watch = try #require(ReadyReviewWatch(candidate: initial, audit: audit([initial]), discoveryScope: arguments, now: then))
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(watch)) as? [String: Any])
        var target = try #require(json["target"] as? [String: Any])
        target["path"] = "relative"
        json["target"] = target
        let damaged = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ReadyReviewWatch.self, from: damaged) }
    }

    private func audit(_ rows: [CleanupCandidate], host: String = "Mac", home: String = "/Users/Fixture",
                       apps: String = "/Applications", version: Int = 2, issues: [ScanIssue]? = nil) -> AuditPayload {
        AuditPayload(schemaVersion: version, createdAt: "fixture", host: host, home: home, applications: apps,
                     candidateBytes: 0, actionableBytes: 0, bytesByRisk: [:], candidates: rows, storageMeasurements: nil,
                     testProductWorkspaces: nil, keptTestBundles: nil, measurementWarnings: nil, scanIssues: issues)
    }

    private func row(id: String = "cache:item", label: String = "Fixture", path: String = "/Fixture/item",
                     category: String = "Caches", bytes: UInt64 = 4096, risk: CandidateRisk = .regenerable,
                     action: String = "trash-path", identifier: String? = nil, deviceSet: String? = nil,
                     fp: CandidateFingerprint? = fp()) -> CleanupCandidate {
        CleanupCandidate(id: id, category: category, label: label, path: path, bytes: bytes, risk: risk, action: action,
                         reason: "", evidence: [], regenerationCost: "", identifier: identifier, deviceSet: deviceSet, fingerprint: fp)
    }
}

private func fp(device: UInt64 = 1, inode: UInt64 = 2, owner: UInt32? = 501, modified: UInt64 = 3, bytes: UInt64 = 5) -> CandidateFingerprint {
    CandidateFingerprint(device: device, inode: inode, owner: owner, modifiedNanoseconds: modified, bytes: bytes)
}
