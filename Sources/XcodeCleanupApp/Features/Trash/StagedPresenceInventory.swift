//  StagedPresenceInventory.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Foundation
import Observation
import XcodeCleanupCore

/// Read-only presentation cache keyed by the entire receipt, never just a reusable path.
@MainActor @Observable
final class StagedPresenceInventory {
    private(set) var states: [StagedTrashItem: StagedItemPresence] = [:]
    private let inspect: @Sendable (StagedTrashItem) -> StagedItemPresence
    @ObservationIgnored private var generation = UUID()

    init(inspect: @escaping @Sendable (StagedTrashItem) -> StagedItemPresence) { self.inspect = inspect }

    func refresh(_ receipts: [StagedTrashItem]) async {
        let token = UUID()
        generation = token
        let result = await Task.detached(priority: .utility) { [inspect] in
            let counts = Dictionary(grouping: receipts, by: \.path)
            var found: [StagedTrashItem: StagedItemPresence] = [:]
            for item in receipts {
                found[item] = counts[item.path]?.count == 1 ? inspect(item) : .unverified
            }
            return found
        }.value
        guard generation == token, !Task.isCancelled else { return }
        states = result
    }

    /// Check the exact action targets again instead of trusting a display snapshot.
    func recheck(_ items: [StagedTrashItem]) -> Bool {
        guard !items.isEmpty && Set(items.map(\.path)).count == items.count else { return false }
        generation = UUID()
        var updated = states
        for item in items { updated[item] = inspect(item) }
        states = updated
        return items.allSatisfy { updated[$0] == .present }
    }
}
