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
    public enum Scope: Equatable, Sendable { case selection, row, recommended, projectBundles(String), recovered(previousCount: Int), spaceGoal(UInt64), criticalSpace }
    public let scope: Scope
    public let requestsPermanentReview: Bool
    public var isRecommendedOnly: Bool { scope == .recommended }

    public init?(auditURL: URL, candidates: [CleanupCandidate]) {
        self.init(auditURL: auditURL, candidates: candidates, scope: .selection)
    }

    /// Build a recoverable-only review independently of any manual selections.
    public static func recommended(auditURL: URL, candidates: [CleanupCandidate]) -> Self? {
        Self(auditURL: auditURL, candidates: candidates.filter(\.isRecommended), scope: .recommended)
    }

    public init?(auditURL: URL, candidates: [CleanupCandidate], scope: Scope, requestsPermanentReview: Bool = false) {
        if case .projectBundles = scope {
            guard !requestsPermanentReview, candidates.allSatisfy(\.isRecommended) else { return nil }
        }
        if case .recovered(let count) = scope {
            guard count >= candidates.count, !requestsPermanentReview, candidates.allSatisfy(\.isRecommended) else { return nil }
        }
        if case .spaceGoal(let target) = scope {
            guard target > 0, !requestsPermanentReview, candidates.allSatisfy(\.isRecommended) else { return nil }
        }
        if scope == .criticalSpace, !candidates.allSatisfy(\.isRecommended) { return nil }
        guard !candidates.isEmpty, candidates.allSatisfy(\.isActionable),
              Set(candidates.map(\.id)).count == candidates.count,
              scope != .row || candidates.count == 1,
              scope != .recommended || candidates.allSatisfy(\.isRecommended),
              !requestsPermanentReview || (scope != .recommended && candidates.allSatisfy({ $0.action == "trash-path" }))
        else { return nil }
        self.auditURL = auditURL
        self.candidates = candidates
        self.scope = scope
        self.requestsPermanentReview = requestsPermanentReview
    }

    public var trashCandidates: [CleanupCandidate] { candidates.filter { !$0.isIrreversible } }
    public var irreversibleCandidates: [CleanupCandidate] { candidates.filter(\.isIrreversible) }
    public var bytes: UInt64 { candidates.reduce(0) { $0 + $1.bytes } }

    /// Preserve the identities and order displayed by the alert, never substitute new suggestions.
    public func checkedCriticalItems(_ ids: Set<String>, permanently: Bool) -> Self? {
        guard scope == .criticalSpace, !ids.isEmpty else { return nil }
        let checked = candidates.filter { ids.contains($0.id) }
        guard checked.count == ids.count else { return nil }
        return Self(auditURL: auditURL, candidates: checked, scope: scope, requestsPermanentReview: permanently)
    }

    public func matches(auditURL: URL?, candidates: [CleanupCandidate]) -> Bool {
        self.auditURL == auditURL && self.candidates == candidates
    }

    public func approvedIDs(
        auditURL: URL?,
        candidates: [CleanupCandidate],
        allowIrreversible: Bool
    ) -> [String]? {
        guard matches(auditURL: auditURL, candidates: candidates),
              !(isRecommendedOnly || requestsPermanentReview) || !allowIrreversible,
              allowIrreversible || irreversibleCandidates.isEmpty else { return nil }
        if case .projectBundles = scope, allowIrreversible { return nil }
        if case .recovered = scope, allowIrreversible { return nil }
        if case .spaceGoal = scope, allowIrreversible { return nil }
        if scope == .criticalSpace, allowIrreversible { return nil }
        return self.candidates.map(\.id)
    }
}
