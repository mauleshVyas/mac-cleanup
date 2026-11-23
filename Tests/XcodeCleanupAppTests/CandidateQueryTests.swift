//
//  CandidateQueryTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.
//

import Testing
@testable import XcodeCleanupApp
@testable import XcodeCleanupCore

struct CandidateQueryTests {
    private var fixtures: [CleanupCandidate] {
        [
            candidate("Zeta", risk: .regenerable, bytes: 10),
            candidate("Alpha", risk: .destructive, bytes: 10),
            candidate("Library", risk: .preserve, bytes: 100)
        ]
    }

    private func candidate(_ name: String, risk: CandidateRisk, bytes: UInt64) -> CleanupCandidate {
        CleanupCandidate(id: name, category: "Caches", label: name, path: "/fixture/\(name)",
                         bytes: bytes, risk: risk, action: "trash-path", reason: "From a prior build",
                         evidence: [], regenerationCost: "", identifier: nil, deviceSet: nil,
                         fingerprint: CandidateFingerprint(device: 1, inode: 2, owner: 501,
                                                           modifiedNanoseconds: 3, bytes: bytes))
    }

    @Test(arguments: [
        (CleanupDestination.smartCleanup, ["Zeta"]), (.protected, ["Library"]),
        (.caches, ["Zeta", "Alpha", "Library"]), (.developer, []), (.staged, []),
        (.growth, []), (.guidance, [])
    ])
    func scopes(_ destination: CleanupDestination, expected: [String]) {
        #expect(CandidateQuery.scope(fixtures, to: destination).map(\.id) == expected)
    }

    @Test(arguments: [
        (CandidateSort.name, ["Alpha", "Library", "Zeta"]),
        (.risk, ["Zeta", "Alpha", "Library"]), (.size, ["Library", "Alpha", "Zeta"])
    ])
    func sorting(_ sort: CandidateSort, expected: [String]) {
        #expect(CandidateQuery.visible(fixtures, filter: .all, searchText: "", sort: sort).map(\.id) == expected)
    }

    @Test(arguments: [
        (CleanupFilter.recommended, "  PRIOR BUILD  ", ["Zeta"]),
        (.actionable, "caches", ["Alpha", "Zeta"]), (.all, "/FIXTURE/lib", ["Library"]),
        (.preserve, "Zeta", [])
    ])
    func filtersAndSearchIntersect(_ filter: CleanupFilter, query: String, expected: [String]) {
        #expect(CandidateQuery.visible(fixtures, filter: filter, searchText: query, sort: .name).map(\.id) == expected)
    }
}
