//  CleanupReview.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import Foundation

public enum CleanupFilter: String, CaseIterable, Identifiable {
    case actionable = "Ready to Clean"
    case recommended = "Safe"
    case all = "All"
    case preserve = "Protected"

    public var id: String { rawValue }
}

public enum CleanupSelection {
    public static func actionableIDs(in candidates: [CleanupCandidate]) -> Set<String> {
        Set(candidates.lazy.filter(\.isActionable).map(\.id))
    }
}

/// The exact audit and selection displayed before a cleanup can be authorized.
public struct CleanupReview: Identifiable, Sendable {
    public let id = UUID()
    public let auditURL: URL
    public let candidates: [CleanupCandidate]
    public let isRecommendedOnly: Bool

    public init?(auditURL: URL, candidates: [CleanupCandidate]) {
        self.init(auditURL: auditURL, candidates: candidates, isRecommendedOnly: false)
    }

    /// Build a recoverable-only review independently of any manual selections.
    public static func recommended(auditURL: URL, candidates: [CleanupCandidate]) -> Self? {
        Self(auditURL: auditURL, candidates: candidates.filter(\.isRecommended), isRecommendedOnly: true)
    }

    private init?(auditURL: URL, candidates: [CleanupCandidate], isRecommendedOnly: Bool) {
        guard !candidates.isEmpty, candidates.allSatisfy(\.isActionable) else { return nil }
        self.auditURL = auditURL
        self.candidates = candidates
        self.isRecommendedOnly = isRecommendedOnly
    }

    public var trashCandidates: [CleanupCandidate] { candidates.filter { !$0.isIrreversible } }
    public var irreversibleCandidates: [CleanupCandidate] { candidates.filter(\.isIrreversible) }
    public var bytes: UInt64 { candidates.reduce(0) { $0 + $1.bytes } }

    public func matches(auditURL: URL?, candidates: [CleanupCandidate]) -> Bool {
        self.auditURL == auditURL && self.candidates == candidates
    }

    public func approvedIDs(
        auditURL: URL?,
        candidates: [CleanupCandidate],
        allowIrreversible: Bool
    ) -> [String]? {
        guard matches(auditURL: auditURL, candidates: candidates),
              !isRecommendedOnly || !allowIrreversible,
              allowIrreversible || irreversibleCandidates.isEmpty else { return nil }
        return self.candidates.map(\.id)
    }
}
