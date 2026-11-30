//  StagedActionTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.

import Foundation
import Testing
@testable import XcodeCleanupApp
@testable import XcodeCleanupCore

@MainActor
struct StagedActionTests {
    @Test(arguments: [true, false])
    func menuTargetsCheckedGroupOrOnlyUncheckedRow(clickedIsSelected: Bool) async throws {
        try await withModel { model, spy in
            let a = receipt("a"), b = receipt("b"), c = receipt("c")
            model.stagedItems = [c, b, a]
            await model.stagedInventory.refresh(model.stagedItems)
            model.selectedStagedIDs = [a.id, b.id]
            let targets = model.stagedActionItems(for: clickedIsSelected ? a : c,
                                                   selectedItems: model.selectedStagedActionItems)
            #expect(targets == (clickedIsSelected ? [b, a] : [c]))
            #expect(model.presentedStagedReview == nil)
            #expect(model.restoringItem == nil)
            #expect(model.selectedStagedIDs == [a.id, b.id])

            model.presentStagedDeletion(for: targets)
            let review = try #require(model.presentedStagedReview)
            #expect(review.items == targets)
            #expect(review.bytes == (clickedIsSelected ? 20 : 10))
            #expect(model.selectedStagedIDs == [a.id, b.id])
            model.presentedStagedReview = nil // Cancel the sheet.
            #expect(!model.deleteStagedPermanently(review, checkedIDs: Set(review.items.map(\.id))))
            #expect(model.stagedItems == [c, b, a])
            #expect(await spy.deleted.isEmpty)
        }
    }

    @Test func selectionWithMissingOrDuplicateReceiptsNeverShrinksToASubset() async throws {
        try await withModel { model, _ in
            let a = receipt("a"), b = receipt("b")
            model.stagedItems = [a]
            model.selectedStagedIDs = [a.id, b.id]
            #expect(model.selectedStagedActionItems.isEmpty)
            model.stagedItems = [a, a]
            #expect(model.selectedStagedActionItems.isEmpty)
            model.presentStagedDeletion(for: [a])
            #expect(model.presentedStagedReview == nil)
            model.stagedItems = [a, b]
            await model.stagedInventory.refresh(model.stagedItems)
            let snapshot = model.selectedStagedActionItems
            model.stagedItems = [a, receipt("b", inode: 42)]
            model.presentStagedDeletion(for: snapshot)
            #expect(model.presentedStagedReview == nil)
            #expect(model.selectedStagedIDs == [a.id, b.id])
        }
    }

    @Test func onlyConfirmedSnapshotReachesDeletionService() async throws {
        try await withModel { model, spy in
            let a = receipt("a"), b = receipt("b"), c = receipt("c")
            model.stagedItems = [a, b, c]
            await model.stagedInventory.refresh(model.stagedItems)
            model.selectedStagedIDs = [a.id, b.id]
            let targets = model.stagedActionItems(for: b, selectedItems: model.selectedStagedActionItems)
            model.presentStagedDeletion(for: targets)
            let review = try #require(model.presentedStagedReview)
            #expect(await spy.deleted.isEmpty)
            // Later checkbox edits cannot widen an open confirmation.
            model.selectedStagedIDs.insert(c.id)
            try #require(model.deleteStagedPermanently(review, checkedIDs: Set(review.items.map(\.id))))
            var calls = spy.calls.makeAsyncIterator()
            #expect(await calls.next() == [a, b])
            #expect(model.stagedItems == [a, b, c])
        }
    }

    @Test func uncheckingAtFinalConfirmationKeepsTheReceiptAndCannotWidenTheReview() async throws {
        try await withModel { model, spy in
            let keep = receipt("keep"), remove = receipt("remove"), unrelated = receipt("unrelated")
            model.stagedItems = [keep, remove, unrelated]
            await model.stagedInventory.refresh(model.stagedItems)
            model.presentStagedDeletion(for: [keep, remove])
            let review = try #require(model.presentedStagedReview)
            #expect(!model.deleteStagedPermanently(review, checkedIDs: []))
            #expect(!model.deleteStagedPermanently(review, checkedIDs: [remove.id, unrelated.id]))
            #expect(await spy.deleted.isEmpty)
            await spy.setResult(.init(deletedPaths: [remove.path], missingPaths: [], logicalBytes: remove.logicalBytes,
                                      freeBytesBefore: 10, freeBytesAfter: 12, failure: nil))
            try #require(model.deleteStagedPermanently(review, checkedIDs: [remove.id]))
            await model.cleanupTask?.value
            #expect(await spy.deleted == [[remove]] && model.stagedItems == [keep, unrelated])
            await model.scanTask?.value
        }
    }

    @Test(arguments: [true, false])
    func permanentReceiptRefreshesOnceEvenAfterPartialDeletionOrAScanFailure(partial: Bool) async throws {
        try await withModel { model, spy in
            let a = receipt("removed"), b = receipt("already-absent"), c = receipt("other")
            let reviewed = partial ? [a, b, c] : [a, b]
            model.stagedItems = [a, b, c]
            model.selectedStagedIDs = Set(reviewed.map(\.id))
            await spy.setResult(.init(deletedPaths: [a.path], missingPaths: [b.path], logicalBytes: 10,
                                      freeBytesBefore: nil, freeBytesAfter: 0, failure: partial ? "Fixture stopped" : nil))
            model.presentStagedDeletion(for: reviewed)
            let review = try #require(model.presentedStagedReview)
            try #require(model.deleteStagedPermanently(review, checkedIDs: Set(review.items.map(\.id))))
            await model.cleanupTask?.value
            await model.scanTask?.value // The spy rejects the audit; the receipt must remain usable.
            let report = try #require(model.presentedCleanupReport)
            #expect(model.lastCleanupReport?.id == report.id && !model.isShowingError)
            #expect(report.deleted.map(\.id) == [a.id] && report.absent.map(\.id) == [b.id])
            #expect(report.unfinished.map(\.id) == (partial ? [c.id] : []))
            #expect(model.stagedItems == [c] && model.scanTask == nil)
            #expect(!model.deleteStagedPermanently(review, checkedIDs: Set(review.items.map(\.id))))
            model.presentedCleanupReport = nil
            model.resumeCleanupRefresh()
            #expect(model.scanTask == nil && !model.isDiscoveryCurrent)
            #expect(await spy.scans == 1 && model.recheckMessage != nil)
            #expect(await spy.deleted == [reviewed])
        }
    }

    @Test func busyModalAndDamagedHistoryBlockReviewAndRestore() async throws {
        let ledger = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: ledger) }
        try await withModel(ledger: ledger) { model, spy in
            let a = receipt("a")
            model.stagedItems = [a]
            model.isWorking = true
            model.presentStagedDeletion(for: [a])
            model.presentRestore(a)
            #expect(model.presentedStagedReview == nil && model.restoringItem == nil)
            model.isWorking = false
            model.isShowingError = true
            model.presentStagedDeletion(for: [a])
            model.presentRestore(a)
            #expect(model.presentedStagedReview == nil && model.restoringItem == nil)
            model.isShowingError = false
            let damaged = Data("{".utf8)
            try damaged.write(to: ledger)
            model.reloadStagedHistory()
            #expect(model.stagedHistoryError != nil)
            model.presentStagedDeletion(for: [a])
            model.presentRestore(a)
            #expect(model.presentedStagedReview == nil && model.restoringItem == nil)
            #expect(try Data(contentsOf: ledger) == damaged)
            #expect(await spy.deleted.isEmpty)
        }
    }

    @Test func restoreRequiresOneIdentifiedReceiptWithAnOriginalLocation() async throws {
        try await withModel { model, _ in
            let a = receipt("a"), b = receipt("b")
            #expect(model.restorableStagedItem(in: [a]) == a)
            #expect(model.restorableStagedItem(in: [a, b]) == nil)
            #expect(model.restorableStagedItem(in: [receipt("legacy", hasOriginal: false)]) == nil)
            #expect(model.restorableStagedItem(in: [receipt("incomplete", hasIdentity: false)]) == nil)
        }
    }

    @Test func onlyVerifiedItemsCountAndAnInvalidGroupNeverBecomesASmallerReview() async throws {
        try await withModel(inspect: { $0.candidateID == "a" ? .present : ($0.candidateID == "b" ? .missing : .unverified) }) { model, spy in
            let a = receipt("a"), b = receipt("b"), c = receipt("c")
            model.stagedItems = [a, b, c]
            await model.stagedInventory.refresh(model.stagedItems)
            #expect(model.stagedInventory.states == [a: .present, b: .missing, c: .unverified])
            #expect(model.bytes(for: .staged) == a.logicalBytes)
            model.selectedStagedIDs = [a.id, b.id]
            #expect(model.selectedStagedActionItems.isEmpty)
            model.presentStagedDeletion(for: [a, b])
            model.presentRestore(c)
            #expect(model.presentedStagedReview == nil && model.restoringItem == nil)
            #expect(model.stagedItems == [a, b, c])
            #expect(await spy.deleted.isEmpty)
        }
    }

    private func withModel(ledger: URL? = nil,
                           inspect: @escaping @Sendable (StagedTrashItem) -> StagedItemPresence = { _ in .present },
                           _ run: (CleanupModel, StagedActionSpy) async throws -> Void) async throws {
        let suite = "mac-cleanup-staged-action-tests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let spy = StagedActionSpy()
        let model = CleanupModel(defaults: defaults, service: spy, loadPersistedData: false,
                                 startMonitoring: false, storage: MenuBarStorage(capacityReader: { (10, 100) }),
                                 stagedStoreURL: ledger, inspectStaged: inspect)
        try await run(model, spy)
    }

    private func receipt(_ name: String, inode: UInt64 = 1, hasOriginal: Bool = true,
                         hasIdentity: Bool = true) -> StagedTrashItem {
        StagedTrashItem(candidateID: name, label: name, path: "/fixture/trash/" + name, logicalBytes: 10,
                        device: 1, inode: inode, owner: hasIdentity ? 501 : nil,
                        modifiedNanoseconds: hasIdentity ? 3 : nil, stagedAt: Date(timeIntervalSince1970: 10),
                        originalPath: hasOriginal ? "/fixture/source/" + name : nil)
    }
}

private actor StagedActionSpy: CleanupOperations {
    enum NoOperation: Error { case fixtureOnly }
    private(set) var deleted: [[StagedTrashItem]] = []
    private(set) var scans = 0
    private var result: PermanentDeleteResult?
    func setResult(_ result: PermanentDeleteResult) { self.result = result }
    nonisolated let calls: AsyncStream<[StagedTrashItem]>
    private let recorder: AsyncStream<[StagedTrashItem]>.Continuation

    init() {
        (calls, recorder) = AsyncStream.makeStream()
    }

    func permanentlyDelete(_ items: [StagedTrashItem]) async throws -> PermanentDeleteResult {
        deleted.append(items)
        recorder.yield(items)
        if let result { return result }
        throw NoOperation.fixtureOnly
    }

    func restore(_ item: StagedTrashItem) async throws -> TrashRestoreResult { throw NoOperation.fixtureOnly }
    func audit(scanRoots: [URL], preferences: CleanupPreferences, requireIdle: Bool,
               progress: @escaping @Sendable (ScanStage) -> Void) async throws -> AuditSession {
        scans += 1
        throw NoOperation.fixtureOnly
    }
    func recheck(_ issue: ScanIssue, preferences: CleanupPreferences,
                 progress: @escaping @Sendable (ScanStage) -> Void) async throws -> ScanRecheck { throw NoOperation.fixtureOnly }
    func apply(auditSession: AuditSession, selectedIDs: [String],
               allowIrreversibleSimulatorDeletion: Bool) async throws -> ApplyOutcome { throw NoOperation.fixtureOnly }
}
