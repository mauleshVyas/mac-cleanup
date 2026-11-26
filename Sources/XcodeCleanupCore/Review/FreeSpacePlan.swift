//  FreeSpacePlan.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Foundation

/// A logical-size proposal for one measured volume. Moving even the whole proposal to Trash
/// does not establish that any disk space has been recovered. This type never authorizes cleanup.
public struct FreeSpacePlan: Sendable {
    public let shortfall: UInt64?
    public let suggested: [CleanupCandidate]
    public let estimatedBytes: UInt64
    public let stillNeeded: UInt64?

    public init(targetBytes: UInt64, availableBytes: UInt64?, candidates: [CleanupCandidate], volumeDevice: UInt64?) {
        let need = availableBytes.map { targetBytes > $0 ? targetBytes - $0 : 0 }
        shortfall = need
        guard let need, need > 0, let volumeDevice else {
            suggested = []; estimatedBytes = 0; stillNeeded = need
            return
        }

        // Include non-actionable rows when resolving ambiguity. A proposed directory must
        // never subsume a separately reported protected path, or be counted with its parent.
        let idCounts = Dictionary(candidates.map { ($0.id, 1) }, uniquingKeysWith: +)
        let inodeCounts = Dictionary(candidates.compactMap(\.fingerprint).map { (FileKey($0), 1) }, uniquingKeysWith: +)
        let paths = candidates.compactMap { candidate in
            candidate.path.flatMap(PathClaim.init).map { (candidate, $0) }
        }
        let pathCounts = Dictionary(paths.map { ($0.1.key, 1) }, uniquingKeysWith: +)
        let ancestors = Set(paths.flatMap { $0.1.parents })
        let eligible = paths.compactMap { candidate, claim -> (CleanupCandidate, Int)? in
            guard claim.isCanonical, candidate.isRecommended, candidate.bytes > 0, !candidate.category.isEmpty,
                  let fp = candidate.fingerprint, fp.device == volumeDevice, fp.owner != nil, fp.inode != 0,
                  idCounts[candidate.id] == 1, inodeCounts[FileKey(fp)] == 1, pathCounts[claim.key] == 1,
                  !ancestors.contains(claim.key), !claim.parents.contains(where: { pathCounts[$0] != nil }),
                  let cost = Self.rebuildCost(id: candidate.id) else { return nil }
            return (candidate, cost)
        }.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            if lhs.0.bytes != rhs.0.bytes { return lhs.0.bytes > rhs.0.bytes }
            return lhs.0.id < rhs.0.id
        }

        var total: UInt64 = 0
        var items: [CleanupCandidate] = []
        for (candidate, _) in eligible {
            let sum = total.addingReportingOverflow(candidate.bytes)
            // Every proposed set must also have a representable, exact total in a later review.
            guard !sum.overflow else { continue }
            total = sum.partialValue
            items.append(candidate)
            if total >= need { break }
        }
        suggested = items
        estimatedBytes = total
        stillNeeded = need > total ? need - total : 0
    }

    /// Only scanner-owned, known regenerable groups. Display labels, category descriptions and
    /// translated regeneration prose cannot assign a cost tier to an unknown candidate.
    private static func rebuildCost(id: String) -> Int? {
        let provider = ["xcodebuildmcp:", "mobilebuildmcp:"].first { id.hasPrefix($0) }
        let group = provider.map { String(id.dropFirst($0.count)) }
        if id.hasPrefix("logs:") || id.hasPrefix("cache:") || id.hasPrefix("codex:cache:")
            || ["codex:logs", "codex:temporary-data", "cocoapods:cache"].contains(id) || group?.hasPrefix("logs:") == true { return 0 }
        if group?.hasPrefix("test-products:") == true { return 1 }
        if id.hasPrefix("documentation:") || id.hasPrefix("dyld-cache:") || id == "xctest-devices" { return 2 }
        if id.hasPrefix("derived-missing:") || id.hasPrefix("derived-packages-only:") || id.hasPrefix("project-build:")
            || group?.hasPrefix("derived-data:") == true { return 3 }
        return nil
    }

    private struct FileKey: Hashable {
        let device: UInt64
        let inode: UInt64
        init(_ fingerprint: CandidateFingerprint) {
            device = fingerprint.device
            inode = fingerprint.inode
        }
    }

    private struct PathClaim {
        let key: String
        let parents: [String]
        let isCanonical: Bool

        init?(_ path: String) {
            guard path.utf8.first == 0x2f, !path.utf8.contains(0) else { return nil }
            var parts: [String] = []
            for bytes in path.utf8.split(separator: 0x2f) {
                let part = String(decoding: bytes, as: UTF8.self)
                if part == "." { continue }
                if part == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
                parts.append(part)
            }
            let canonical = "/" + parts.joined(separator: "/")
            isCanonical = !parts.isEmpty && canonical.utf8.elementsEqual(path.utf8)
            // Without filesystem access, err on the side of a collision on case-sensitive volumes.
            key = canonical.lowercased()
            var ancestors: [String] = []
            var parent = "/"
            for part in parts {
                ancestors.append(parent)
                parent = (parent == "/" ? parent : parent + "/") + part.lowercased()
            }
            parents = ancestors
        }
    }
}
