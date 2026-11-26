//  FreeSpacePlanTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Testing
@testable import XcodeCleanupCore

struct FreeSpacePlanTests {
    @Test
    func unknownReadingOrAlreadyMetTargetDoesNotSuggestAnything() {
        let items = [row(1, 9)]
        let unknown = FreeSpacePlan(targetBytes: 100, availableBytes: nil, candidates: items, volumeDevice: 1)
        #expect(unknown.shortfall == nil)
        #expect(unknown.stillNeeded == nil)
        #expect(unknown.estimatedBytes == 0 && unknown.suggested.isEmpty)
        for target: UInt64 in [0, 50, 100] {
            let met = FreeSpacePlan(targetBytes: target, availableBytes: 100, candidates: items, volumeDevice: 1)
            #expect(met.shortfall == 0 && met.stillNeeded == 0 && met.suggested.isEmpty)
        }
    }

    @Test
    func suggestionsPreferCheapStableGroupsThenLargestAndStopWhenCovered() {
        let largeBuild = row(1, 200, id: "mobilebuildmcp:derived-data:Demo")
        let test = row(2, 32, id: "xcodebuildmcp:test-products:Demo:old.xctestproducts")
        let log = row(3, 10, id: "logs:b")
        let cache = row(4, 10, id: "cache:a")
        let small = row(5, 6, id: "codex:logs")
        let medium = row(6, 20, id: "documentation:Doc")
        let items = [largeBuild, test, log, cache, small, medium]
        for order in [items, Array(items.reversed())] {
            let plan = FreeSpacePlan(targetBytes: 60, availableBytes: 10, candidates: order, volumeDevice: 1)
            #expect(plan.suggested.map(\.id) == [cache.id, log.id, small.id, test.id])
            #expect(plan.shortfall == 50 && plan.estimatedBytes == 58 && plan.stillNeeded == 0)
            let full = FreeSpacePlan(targetBytes: 300, availableBytes: 0, candidates: order, volumeDevice: 1)
            #expect(full.suggested.map(\.id) == [cache.id, log.id, small.id, test.id, medium.id, largeBuild.id])
            #expect(full.estimatedBytes == 278 && full.stillNeeded == 22)
        }
    }

    @Test
    func unclearEligibilityOrVolumeCannotContributeToTheEstimate() {
        let valid = row(1, 4)
        let rows = [valid, row(2, 100, device: 2), row(3, 100, owner: nil), row(4, 100, inode: 0),
                    row(5, 100, risk: .destructive), row(6, 100, risk: .preserve), row(7, 100, action: "simctl-delete-device"),
                    row(8, 100, id: "unknown-cost"), row(9, 100, path: "/bad/../other"), row(10, 0),
                    row(11, 100, hasFingerprint: false), row(12, 100, path: "relative")]
        let plan = FreeSpacePlan(targetBytes: 100, availableBytes: 0, candidates: rows, volumeDevice: 1)
        #expect(plan.suggested == [valid])
        #expect(plan.estimatedBytes == 4 && plan.stillNeeded == 96)
        let unknownDevice = FreeSpacePlan(targetBytes: 100, availableBytes: 2, candidates: rows, volumeDevice: nil)
        #expect(unknownDevice.suggested.isEmpty && unknownDevice.estimatedBytes == 0)
        #expect(unknownDevice.shortfall == 98 && unknownDevice.stillNeeded == 98)
    }

    @Test
    func aliasesAndOverlappingPathsIncludingProtectedChildrenAreNotSuggested() {
        let safeSibling = row(1, 4, path: "/cache-other")
        let rows = [safeSibling,
                    row(2, 10, path: "/cache"), row(3, 1, path: "/CACHE/protected-child", risk: .preserve),
                    row(4, 10, path: "/joint"), row(5, 10, path: "/joint/subfolder"), row(6, 1, path: "/joint/subfolder/leaf"),
                    row(7, 11, path: "/aliased"), row(8, 11, path: "/unused/../aliased"),
                    row(9, 11, inode: 111), row(10, 11, inode: 111),
                    row(11, 11, id: "cache:duplicate"), row(12, 11, id: "cache:duplicate", risk: .preserve)]
        let result = FreeSpacePlan(targetBytes: 100, availableBytes: 0, candidates: rows, volumeDevice: 1)
        #expect(result.suggested == [safeSibling])
        #expect(result.estimatedBytes == 4 && result.stillNeeded == 96)
    }

    @Test
    func unrepresentableSelectionIsNeverPassedIntoAReview() {
        let almost = row(1, .max - 2), overflow = row(2, 3), fits = row(3, 2)
        let plan = FreeSpacePlan(targetBytes: .max, availableBytes: 0, candidates: [overflow, fits, almost], volumeDevice: 1)
        #expect(plan.suggested == [almost, fits])
        #expect(plan.estimatedBytes == .max && plan.stillNeeded == 0)
        let partial = FreeSpacePlan(targetBytes: .max, availableBytes: 0, candidates: [overflow, almost], volumeDevice: 1)
        #expect(partial.suggested == [almost])
        #expect(partial.estimatedBytes == .max - 2 && partial.stillNeeded == 2)
    }

    private func row(_ number: UInt64, _ bytes: UInt64, id: String? = nil, path: String? = nil,
                     risk: CandidateRisk = .regenerable, action: String = "trash-path", device: UInt64 = 1,
                     inode: UInt64? = nil, owner: UInt32? = 501, hasFingerprint: Bool = true) -> CleanupCandidate {
        let fingerprint = CandidateFingerprint(device: device, inode: inode ?? number, owner: owner, modifiedNanoseconds: 5, bytes: bytes)
        return CleanupCandidate(id: id ?? "cache:item-\(number)", category: "明細", label: "Angaben", path: path ?? "/fixture/\(number)",
                                bytes: bytes, risk: risk, action: action, reason: "", evidence: [], regenerationCost: "texte",
                                identifier: nil, deviceSet: nil, fingerprint: hasFingerprint ? fingerprint : nil)
    }
}
