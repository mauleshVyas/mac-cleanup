//  Created by Maulesh Vyas on 26/11/2026.
import Foundation
import Testing
@testable import XcodeCleanupApp
@testable import XcodeCleanupCore

@MainActor struct SessionJournalTests {
    @Test func permanentDeletionAndMissingPathsRemainDistinctInSavedHistory() throws {
        let suite = UUID().uuidString, defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let items = ["one", "two"].map { name in
            StagedTrashItem(candidateID: name, label: name, path: "/fixture/trash/" + name, logicalBytes: 10, device: 1,
                            inode: 3, owner: nil, modifiedNanoseconds: nil, stagedAt: .now)
        }
        let result = PermanentDeleteResult(deletedPaths: [items[0].path], missingPaths: [items[1].path],
                                           logicalBytes: 10, freeBytesBefore: 20, freeBytesAfter: 18, failure: nil)
        let log = CleanupSessionJournal(defaults: defaults)
        log.record(CleanupRunReport(deletion: result, reviewed: items, warnings: []), kind: .permanent)
        let row = try #require(CleanupSessionJournal(defaults: defaults).entries.first)
        #expect(row.deleted == 1 && row.absent == 1 && row.sourceSession == nil)
        #expect(row.before == 20 && row.after == 18)
        log.recordUnconfirmed(kind: .cleanup, count: 2)
        #expect(log.entries.first?.unfinished == 2 && log.entries.first?.before == nil)
    }
    @Test func historyIsBoundedAndCorruptionDoesNotOverwritePriorData() throws {
        let suite = UUID().uuidString, defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let log = CleanupSessionJournal(defaults: defaults)
        for count in 0..<56 { log.recordRestore(count: count, unfinished: 0, before: nil, after: 0, partial: false) }
        let reopened = CleanupSessionJournal(defaults: defaults)
        #expect(reopened.entries.count == 50)
        #expect(reopened.entries.first?.restored == 55 && reopened.entries.last?.restored == 6)
        #expect(reopened.entries.first?.before == nil && reopened.entries.first?.after == 0)
        let key = "cleanup.session-journal.v1"
        defaults.set(Data([1, 2, 3]), forKey: key)
        let damaged = CleanupSessionJournal(defaults: defaults)
        damaged.recordRestore(count: 1, unfinished: 0, before: nil, after: nil, partial: false)
        #expect(damaged.unreadable && damaged.entries.count == 1)
        #expect(defaults.data(forKey: key) == Data([1, 2, 3]))
    }

    @Test func groupRestoreRechecksDiskReceiptsAndRecordsOnlyConfirmedMoves() async throws {
        let suite = UUID().uuidString, defaults = try #require(UserDefaults(suiteName: suite))
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: file) }
        let fake = try FakeCleanup(), session = UUID().uuidString
        let items = (1...2).map { index in
            StagedTrashItem(candidateID: "item\(index)", label: "item\(index)", path: "/fixture/trash/\(index)",
                            logicalBytes: 100, device: 1, inode: UInt64(index), owner: 501, modifiedNanoseconds: 1,
                            stagedAt: Date(timeIntervalSince1970: 1234.567), originalPath: "/fixture/source/\(index)",
                            cleanupSessionID: session)
        }
        try StagedTrashStore.save(items, to: file)
        let model = CleanupModel(defaults: defaults, service: fake, loadPersistedData: false, startMonitoring: false,
                                 storage: MenuBarStorage(capacityReader: { (10, 100) }), stagedStoreURL: file,
                                 inspectStaged: { _ in .present })
        model.stagedItems = items // Live receipts carry more timestamp precision than the saved copy.
        model.reviewSessionRestore(items); await model.cleanupTask?.value
        let olderReview = try #require(model.batchReview)
        try StagedTrashStore.save([items[1]], to: file)
        model.confirmSessionRestore(olderReview)
        #expect(model.isShowingError && model.batchReview == nil && model.journal.entries.isEmpty)
        #expect(await fake.batchCalls.isEmpty)
        model.isShowingError = false
        try StagedTrashStore.save(items, to: file)
        model.reviewSessionRestore(items); await model.cleanupTask?.value
        let review = try #require(model.batchReview)
        model.confirmSessionRestore(review); await model.cleanupTask?.value
        #expect(await fake.batchCalls == [items])
        #expect(try StagedTrashStore.load(from: file).map(\.path) == [items[1].path])
        let entry = try #require(CleanupSessionJournal(defaults: defaults).entries.first)
        #expect(entry.restored == 1 && entry.unfinished == 1 && entry.partial)
        #expect(entry.before == 10 && entry.after == 10)
    }
}
