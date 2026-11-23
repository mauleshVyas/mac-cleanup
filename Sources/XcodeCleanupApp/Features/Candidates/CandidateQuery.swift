//  CandidateQuery.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import Foundation
import XcodeCleanupCore

/// Read-only presentation rules; never authorizes a cleanup.
enum CandidateQuery {
    static func scope(_ candidates: [CleanupCandidate], to destination: CleanupDestination) -> [CleanupCandidate] {
        switch destination {
        case .overview: return candidates
        case .growth, .guidance: return []
        case .smartCleanup: return candidates.filter(\.isRecommended)
        case .protected: return candidates.filter { $0.risk == .preserve }
        case .staged: return []
        default:
            guard let area = destination.area else { return [] }
            return candidates.filter { $0.area == area }
        }
    }

    static func visible(
        _ candidates: [CleanupCandidate], filter: CleanupFilter, searchText: String, sort: CandidateSort
    ) -> [CleanupCandidate] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = candidates.filter { candidate in
            let matchesFilter: Bool = switch filter {
            case .actionable: candidate.isActionable
            case .recommended: candidate.isRecommended
            case .all: true
            case .preserve: candidate.risk == .preserve
            }
            let matchesSearch = query.isEmpty
                || candidate.label.localizedCaseInsensitiveContains(query)
                || candidate.category.localizedCaseInsensitiveContains(query)
                || candidate.reason.localizedCaseInsensitiveContains(query)
                || candidate.path?.localizedCaseInsensitiveContains(query) == true
            return matchesFilter && matchesSearch
        }

        switch sort {
        case .size:
            return filtered.sorted { lhs, rhs in
                lhs.bytes == rhs.bytes
                    ? lhs.label.localizedStandardCompare(rhs.label) == .orderedAscending
                    : lhs.bytes > rhs.bytes
            }
        case .name:
            return filtered.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        case .risk:
            let order: [CandidateRisk: Int] = [.regenerable: 0, .destructive: 1, .preserve: 2]
            return filtered.sorted { lhs, rhs in
                order[lhs.risk, default: 3] == order[rhs.risk, default: 3]
                    ? lhs.bytes > rhs.bytes
                    : order[lhs.risk, default: 3] < order[rhs.risk, default: 3]
            }
        }
    }
}
