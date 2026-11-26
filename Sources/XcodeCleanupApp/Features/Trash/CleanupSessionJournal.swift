//  Created by Maulesh Vyas on 26/11/2026.
import Foundation
import Observation
import XcodeCleanupCore

/// Local summaries only: no paths, candidate IDs, or deletion/restore authority.
@MainActor @Observable
final class CleanupSessionJournal {
    struct Entry: Codable, Identifiable {
        enum Kind: String, Codable { case cleanup, permanent, restore }
        let id: UUID
        let date: Date
        let kind: Kind
        let moved, deleted, absent, skipped, unfinished, restored: Int
        let before, after: UInt64?
        let partial: Bool
        let sourceSession: String?
    }
    private let defaults: UserDefaults
    private static let key = "cleanup.session-journal.v1"
    static let limit = 50
    private(set) var entries: [Entry] = []
    private(set) var unreadable = false

    init(defaults: UserDefaults) {
        self.defaults = defaults
        guard defaults.object(forKey: Self.key) != nil else { return }
        if let data = defaults.data(forKey: Self.key), let rows = try? JSONDecoder().decode([Entry].self, from: data),
           rows.count <= Self.limit, Set(rows.map(\.id)).count == rows.count {
            entries = rows
        } else { unreadable = true }
    }

    func record(_ report: CleanupRunReport, kind: Entry.Kind, tracked: [StagedTrashItem] = []) {
        let sessions = Set(tracked.compactMap(\.cleanupSessionID))
        append(Entry(id: report.id, date: .now, kind: kind, moved: report.moved.count, deleted: report.deleted.count,
                     absent: report.absent.count, skipped: report.skipped.count, unfinished: report.unfinished.count, restored: 0,
                     before: report.freeBefore, after: report.freeAfter, partial: !report.problems.isEmpty,
                     sourceSession: kind == .cleanup && sessions.count == 1 ? sessions.first : nil))
    }
    func recordRestore(count: Int, unfinished: Int, before: UInt64?, after: UInt64?, partial: Bool) {
        append(Entry(id: UUID(), date: .now, kind: .restore, moved: 0, deleted: 0, absent: 0, skipped: 0,
                     unfinished: unfinished, restored: count, before: before, after: after, partial: partial, sourceSession: nil))
    }
    /// A thrown service error supplies no per-item confirmations or reliable
    /// before/after pair. Do not manufacture a zero-byte change or a restore link.
    func recordUnconfirmed(kind: Entry.Kind, count: Int) {
        append(Entry(id: UUID(), date: .now, kind: kind, moved: 0, deleted: 0, absent: 0, skipped: 0,
                     unfinished: count, restored: 0, before: nil, after: nil, partial: true, sourceSession: nil))
    }
    private func append(_ entry: Entry) {
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(Self.limit))
        if !unreadable, let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: Self.key) }
    }
}
