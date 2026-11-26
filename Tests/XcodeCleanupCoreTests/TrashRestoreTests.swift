//
//  TrashRestoreTests.swift
//  XcodeCleanup
//
//  Created by Maulesh Vyas on 17/11/26.
//

import Darwin
import Foundation
import Testing
@testable import XcodeCleanupCore

struct TrashRestoreTests {
    @Test
    func restoresFileToExactRecordedLocationAndLeavesUnselectedItem() async throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let item = try fixture.receipt("selected")
        let unselected = try fixture.receipt("unselected")
        let result = try await fixture.restore(item)
        #expect(result.trashPath == item.path)
        #expect(result.restoredPath == item.originalPath)
        #expect(try Data(contentsOf: URL(fileURLWithPath: result.restoredPath)) == Data([1, 2, 3]))
        #expect(!FileManager.default.fileExists(atPath: item.path))
        #expect(FileManager.default.fileExists(atPath: unselected.path))
    }

    @Test
    func restoresDirectoryWithoutChangingItsContents() async throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let folder = fixture.trash.appendingPathComponent("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data([7]).write(to: folder.appendingPathComponent("child"))
        let item = try fixture.receiptForExisting("folder")
        let result = try await fixture.restore(item)
        #expect(try Data(contentsOf: URL(fileURLWithPath: result.restoredPath).appendingPathComponent("child")) == Data([7]))
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test(arguments: ["file", "directory", "dangling-link"])
    func destinationConflictNeverOverwritesOrMerges(kind: String) async throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let item = try fixture.receipt("selected")
        let original = try #require(item.originalPath)
        switch kind {
        case "file": try Data([9]).write(to: URL(fileURLWithPath: original))
        case "directory": try FileManager.default.createDirectory(atPath: original, withIntermediateDirectories: false)
        default: try FileManager.default.createSymbolicLink(atPath: original, withDestinationPath: fixture.root.appendingPathComponent("missing").path)
        }
        await #expect(throws: TrashRestoreError.destinationExists(original)) { try await fixture.restore(item) }
        #expect(try Data(contentsOf: URL(fileURLWithPath: item.path)) == Data([1, 2, 3]))
        var info = stat()
        #expect(lstat(original, &info) == 0)
        if kind == "file" { #expect(try Data(contentsOf: URL(fileURLWithPath: original)) == Data([9])) }
        if kind == "directory" { #expect(try FileManager.default.contentsOfDirectory(atPath: original).isEmpty) }
        if kind == "dangling-link" { #expect((info.st_mode & S_IFMT) == S_IFLNK) }
    }

    @Test
    func destinationCreatedDuringUsageCheckRemainsUntouched() async throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let item = try fixture.receipt("selected")
        let original = try #require(item.originalPath)
        await #expect(throws: TrashRestoreError.destinationExists(original)) {
            try await CleanupService().restore(item, trashRoot: fixture.trash, allowedRoot: fixture.root) {
                try Data([9]).write(to: URL(fileURLWithPath: original), options: .withoutOverwriting)
            }
        }
        #expect(try Data(contentsOf: URL(fileURLWithPath: original)) == Data([9]))
        #expect(FileManager.default.fileExists(atPath: item.path))
    }

    @Test(arguments: ["replaced", "modified", "symlink", "missing"])
    func changedReceiptIdentityIsRejected(change: String) async throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let item = try fixture.receipt("selected")
        switch change {
        case "modified":
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: item.path)
        case "replaced":
            try FileManager.default.moveItem(atPath: item.path, toPath: fixture.trash.appendingPathComponent("preserved-original").path)
            try Data([9]).write(to: URL(fileURLWithPath: item.path))
        case "symlink":
            try FileManager.default.removeItem(atPath: item.path)
            try FileManager.default.createSymbolicLink(atPath: item.path, withDestinationPath: fixture.destination.path)
        default: try FileManager.default.removeItem(atPath: item.path)
        }
        await #expect(throws: TrashRestoreError.identityChanged(item.path)) { try await fixture.restore(item) }
        #expect(!FileManager.default.fileExists(atPath: try #require(item.originalPath)))
    }

    @Test(arguments: ["trash", "parent", "ancestor", "home"])
    func redirectedDirectoriesAreRejected(location: String) async throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let nested = fixture.destination.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        let original = nested.appendingPathComponent("selected").path
        let item = try fixture.receipt("selected", originalPath: original)
        let redirected: URL
        switch location {
        case "trash": redirected = fixture.trash
        case "parent": redirected = nested
        case "ancestor": redirected = fixture.destination
        default: redirected = fixture.root
        }
        let moved = redirected.deletingLastPathComponent().appendingPathComponent(redirected.lastPathComponent + "-moved")
        try FileManager.default.moveItem(at: redirected, to: moved)
        defer { try? FileManager.default.removeItem(at: moved) }
        try FileManager.default.createSymbolicLink(at: redirected, withDestinationURL: moved)
        let expected: TrashRestoreError = switch location {
        case "trash": .unsafeTrash(fixture.trash.path)
        case "home": .unsafeDestination(fixture.root.path)
        default: .unsafeDestination(nested.path)
        }
        await #expect(throws: expected) { try await fixture.restore(item) }
        #expect(!FileManager.default.fileExists(atPath: original))
        #expect(FileManager.default.fileExists(atPath: item.path))
    }

    @Test
    func missingParentIsNotRecreated() async throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let absent = fixture.destination.appendingPathComponent("missing")
        let item = try fixture.receipt("selected", originalPath: absent.appendingPathComponent("selected").path)
        await #expect(throws: TrashRestoreError.unsafeDestination(absent.path)) { try await fixture.restore(item) }
        #expect(!FileManager.default.fileExists(atPath: absent.path))
        #expect(FileManager.default.fileExists(atPath: item.path))
    }

    @Test(arguments: ["outside", "home", "trash", "inside-trash", "noncanonical"])
    func destinationMustBeInsideAllowedHomeAndOutsideTrash(location: String) async throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let destination: String
        switch location {
        case "home": destination = fixture.root.path
        case "trash": destination = fixture.trash.path
        case "inside-trash": destination = fixture.trash.appendingPathComponent("another").path
        case "noncanonical": destination = fixture.destination.path + "/../selected"
        default: destination = fixture.root.path + "-outside/selected"
        }
        let item = try fixture.receipt("selected", originalPath: destination)
        await #expect(throws: TrashRestoreError.unsafeDestination(destination)) { try await fixture.restore(item) }
        #expect(FileManager.default.fileExists(atPath: item.path))
    }

    @Test
    func caseAliasedTrashIsNotAnAllowedDestination() async throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let alias = fixture.root.appendingPathComponent(".TRASH")
        // On case-sensitive volumes this alias does not exist, which is also
        // rejected because restore never creates a missing destination parent.
        let item = try fixture.receipt("selected", originalPath: alias.appendingPathComponent("another").path)
        let rejectedPath = FileManager.default.fileExists(atPath: alias.path)
            ? try #require(item.originalPath) : alias.path
        await #expect(throws: TrashRestoreError.unsafeDestination(rejectedPath)) { try await fixture.restore(item) }
        #expect(FileManager.default.fileExists(atPath: item.path))
        #expect(!FileManager.default.fileExists(atPath: alias.appendingPathComponent("another").path))
    }

    @Test
    func oldReceiptDecodesButCannotRestoreWithoutOriginalLocation() async throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let item = try fixture.receipt("selected")
        let data = try JSONEncoder().encode(item)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "originalPath")
        json.removeValue(forKey: "cleanupSessionID")
        let legacy = try JSONDecoder().decode(StagedTrashItem.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(legacy.originalPath == nil)
        #expect(legacy.cleanupSessionID == nil)
        await #expect(throws: TrashRestoreError.unknownOriginalLocation) { try await fixture.restore(legacy) }
        #expect(FileManager.default.fileExists(atPath: item.path))
    }

    @Test
    func newReceiptRoundTripsOriginalLocationAndSession() throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let item = try fixture.receipt("selected")
        let restored = try JSONDecoder().decode(StagedTrashItem.self, from: JSONEncoder().encode(item))
        #expect(restored == item)
    }

    @Test
    func reviewAuthorizesOnlyUnchangedSelectedReceipts() throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let selected = try fixture.receipt("selected")
        let unselected = try fixture.receipt("unselected")
        let review = try #require(StagedTrashReview(items: [selected]))
        #expect(review.approvedItems(currentItems: [unselected, selected]) == [selected])
        #expect(review.bytes == selected.logicalBytes)
        #expect(review.approvedItems(currentItems: [unselected]) == nil)
        #expect(review.approvedItems(currentItems: [selected, selected]) == nil)
        #expect(StagedTrashReview(items: []) == nil)
        #expect(StagedTrashReview(items: [selected, selected]) == nil)
        let changed = try fixture.receiptForExisting("selected", originalPath: fixture.destination.appendingPathComponent("different").path)
        #expect(review.approvedItems(currentItems: [changed]) == nil)
    }

    @Test(arguments: ["/Applications/Xcode.app/Contents/MacOS/Xcode", "/usr/bin/xcodebuild", "/usr/bin/swift", "/usr/bin/xctest"])
    func runningDevelopmentToolsBlockRestore(command: String) throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let item = try fixture.receipt("selected")
        #expect(throws: TrashRestoreError.developmentToolsRunning) {
            try CleanupService.validateRestoreUsage(item, processOutput: command, openFilesOutput: "")
        }
    }

    @Test
    func openHandlesBlockRestoreAndUnrelatedFilesDoNot() throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let item = try fixture.receipt("selected")
        for opened in [item.path, item.path + "/child", try #require(item.originalPath)] {
            let protectedPath = opened.hasPrefix(item.path) ? item.path : opened
            #expect(throws: TrashRestoreError.itemInUse(protectedPath)) {
                try CleanupService.validateRestoreUsage(item, processOutput: "/bin/zsh", openFilesOutput: "p123\nn\(opened)\n")
            }
        }
        try CleanupService.validateRestoreUsage(item, processOutput: "/bin/zsh", openFilesOutput: "n\(item.path)-unrelated\n")
    }

    @Test
    func failedUsageInspectionLeavesReceiptUntouched() async throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let item = try fixture.receipt("selected")
        await #expect(throws: TrashRestoreError.usageCheckUnavailable) {
            try await CleanupService().restore(item, trashRoot: fixture.trash, allowedRoot: fixture.root) {
                throw TrashRestoreError.usageCheckUnavailable
            }
        }
        #expect(FileManager.default.fileExists(atPath: item.path))
        #expect(!FileManager.default.fileExists(atPath: try #require(item.originalPath)))
    }
}

struct StagedPresenceTests {
    @Test
    func presentAndAbsentAtRecordedNameAreReadOnlyObservations() throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let item = try fixture.receipt("selected")
        #expect(CleanupService.stagedPresence(of: item, trashRoot: fixture.trash) == .present)
        #expect(try Data(contentsOf: URL(fileURLWithPath: item.path)) == Data([1, 2, 3]))
        let elsewhere = fixture.destination.appendingPathComponent("name chosen in Finder")
        try FileManager.default.moveItem(atPath: item.path, toPath: elsewhere.path)
        #expect(CleanupService.stagedPresence(of: item, trashRoot: fixture.trash) == .missing)
        #expect(try Data(contentsOf: elsewhere) == Data([1, 2, 3]))
    }

    @Test
    func verifiedDirectoryIsPresentWithoutExaminingContents() throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let folder = fixture.trash.appendingPathComponent("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let item = try fixture.receiptForExisting("folder")
        #expect(CleanupService.stagedPresence(of: item, trashRoot: fixture.trash) == .present)
    }

    @Test
    func sameNameReplacementAndModifiedItemAreNotCounted() throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let item = try fixture.receipt("selected")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: item.path)
        #expect(CleanupService.stagedPresence(of: item, trashRoot: fixture.trash) == .unverified)
        let updated = try fixture.receiptForExisting("selected")
        try FileManager.default.moveItem(atPath: item.path, toPath: fixture.destination.appendingPathComponent("original").path)
        try Data([9]).write(to: URL(fileURLWithPath: item.path))
        #expect(CleanupService.stagedPresence(of: updated, trashRoot: fixture.trash) == .unverified)
    }

    @Test(arguments: ["owner", "modifiedNanoseconds"])
    func incompleteReceiptsAreNeverReportedAsVerified(missingField: String) throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let receipt = try fixture.receipt("selected")
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(receipt)) as? [String: Any])
        json.removeValue(forKey: missingField)
        let incomplete = try JSONDecoder().decode(StagedTrashItem.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(CleanupService.stagedPresence(of: incomplete, trashRoot: fixture.trash) == .unverified)
        try FileManager.default.removeItem(atPath: receipt.path)
        #expect(CleanupService.stagedPresence(of: incomplete, trashRoot: fixture.trash) == .unverified)
    }

    @Test(arguments: ["/sub/child", "/../outside", "/sub/\u{0301}child", "/.", "/", "/null\0suffix"])
    func unsafeReceiptPathsAreNotLookedUp(suffix: String) throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let item = try fixture.receipt("selected")
        let unsafe = StagedTrashItem(candidateID: item.candidateID, label: item.label, path: fixture.trash.path + suffix,
                                     logicalBytes: item.logicalBytes, device: item.device, inode: item.inode,
                                     owner: item.owner, modifiedNanoseconds: item.modifiedNanoseconds, stagedAt: item.stagedAt)
        #expect(CleanupService.stagedPresence(of: unsafe, trashRoot: fixture.trash) == .unverified)
    }

    @Test
    func danglingLeafAndRedirectedOrMissingTrashAreNotAbsence() throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let link = fixture.trash.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.destination.appendingPathComponent("absent"))
        let item = try fixture.receiptForExisting("link")
        #expect(CleanupService.stagedPresence(of: item, trashRoot: fixture.trash) == .unverified)
        let renamed = fixture.root.appendingPathComponent("real-directory")
        try FileManager.default.moveItem(at: fixture.trash, to: renamed)
        #expect(CleanupService.stagedPresence(of: item, trashRoot: fixture.trash) == .unverified)
        try FileManager.default.createSymbolicLink(at: fixture.trash, withDestinationURL: renamed)
        #expect(CleanupService.stagedPresence(of: item, trashRoot: fixture.trash) == .unverified)
    }

    @Test(.enabled(if: geteuid() != 0))
    func unreadableTrashDoesNotImplyAnAbsentItem() throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let item = try fixture.receipt("selected")
        try FileManager.default.removeItem(atPath: item.path)
        try #require(chmod(fixture.trash.path, 0) == 0)
        defer { _ = chmod(fixture.trash.path, 0o700) }
        #expect(CleanupService.stagedPresence(of: item, trashRoot: fixture.trash) == .unverified)
    }

    @Test(arguments: [true, false])
    func aRootReplacedDuringTheInspectionInvalidatesEitherResult(leafExists: Bool) throws {
        let fixture = try RestoreFixture()
        defer { fixture.remove() }
        let item = try fixture.receipt("selected")
        if !leafExists { try FileManager.default.removeItem(atPath: item.path) }
        let observation = CleanupService.stagedPresence(of: item, trashRoot: fixture.trash) {
            try FileManager.default.moveItem(at: fixture.trash, to: fixture.root.appendingPathComponent("displaced"))
            try FileManager.default.createDirectory(at: fixture.trash, withIntermediateDirectories: false)
        }
        #expect(observation == .unverified)
    }
}

struct BatchRestoreTests {
    @Test func preflightIsReadOnlyAndConfirmationRestoresExactlyTheReviewedSet() async throws {
        let f = try RestoreFixture()
        defer { f.remove() }
        let items = try ["one", "two"].map { try f.receipt($0) }
        let untouched = try f.receipt("unselected")
        try await CleanupService().preflightRestore(items, trashRoot: f.trash, allowedRoot: f.root, validateUsage: {})
        #expect(items.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        let result = try await CleanupService().restoreBatch(items, trashRoot: f.trash, allowedRoot: f.root, validateUsage: {})
        #expect(result.failure == nil)
        #expect(result.restored.map(\.trashPath) == items.map(\.path))
        #expect(result.restored.map(\.restoredPath) == items.compactMap(\.originalPath))
        #expect(items.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        #expect(FileManager.default.fileExists(atPath: untouched.path))
    }

    @Test(arguments: ["collision", "missing-parent", "symlink", "replacement"])
    func preexistingFailureOnLastItemChangesNothing(_ obstacle: String) async throws {
        let f = try RestoreFixture()
        defer { f.remove() }
        let first = try f.receipt("one")
        let parent = obstacle == "missing-parent" ? f.destination.appendingPathComponent("absent") : f.destination
        let destination = parent.appendingPathComponent("two")
        let last = try f.receipt("two", originalPath: destination.path)
        let expected: TrashRestoreError
        switch obstacle {
        case "collision":
            try Data([9]).write(to: destination)
            expected = .destinationExists(destination.path)
        case "missing-parent":
            expected = .unsafeDestination(parent.path)
        case "symlink":
            try FileManager.default.moveItem(atPath: last.path, toPath: f.root.appendingPathComponent("real").path)
            try FileManager.default.createSymbolicLink(atPath: last.path, withDestinationPath: f.root.appendingPathComponent("real").path)
            expected = .identityChanged(last.path)
        default:
            try FileManager.default.moveItem(atPath: last.path, toPath: f.root.appendingPathComponent("real").path)
            try Data([9]).write(to: URL(fileURLWithPath: last.path))
            expected = .identityChanged(last.path)
        }
        await #expect(throws: expected) {
            try await CleanupService().restoreBatch([first, last], trashRoot: f.trash, allowedRoot: f.root, validateUsage: {})
        }
        #expect(try Data(contentsOf: URL(fileURLWithPath: first.path)) == Data([1, 2, 3]))
        #expect(!FileManager.default.fileExists(atPath: try #require(first.originalPath)))
        if obstacle == "collision" { #expect(try Data(contentsOf: destination) == Data([9])) }
    }

    @Test(arguments: ["collision", "source", "parent"])
    func laterFailureReturnsOnlyConfirmedMovesAndNeverOverwrites(_ obstacle: String) async throws {
        let f = try RestoreFixture()
        defer { f.remove() }
        let laterParent = f.root.appendingPathComponent("SecondParent")
        try FileManager.default.createDirectory(at: laterParent, withIntermediateDirectories: false)
        let secondDestination = laterParent.appendingPathComponent("two")
        let first = try f.receipt("one"), second = try f.receipt("two", originalPath: secondDestination.path), third = try f.receipt("three")
        let result = try await CleanupService().restoreBatch([first, second, third], trashRoot: f.trash, allowedRoot: f.root, validateUsage: {}) { index in
            guard index == 1 else { return }
            switch obstacle {
            case "collision":
                try Data([9]).write(to: secondDestination, options: .withoutOverwriting)
            case "source":
                try FileManager.default.moveItem(atPath: second.path, toPath: f.root.appendingPathComponent("preserved").path)
                try Data([9]).write(to: URL(fileURLWithPath: second.path), options: .withoutOverwriting)
            default:
                try FileManager.default.moveItem(at: laterParent, to: f.root.appendingPathComponent("priorParent"))
                try FileManager.default.createDirectory(at: laterParent, withIntermediateDirectories: false)
            }
        }
        let expected: TrashRestoreError = switch obstacle {
        case "collision": .destinationExists(secondDestination.path)
        case "source": .identityChanged(second.path)
        default: .unsafeDestination(laterParent.path)
        }
        #expect(result.failure == expected.localizedDescription)
        #expect(result.restored.map(\.trashPath) == [first.path])
        #expect(try Data(contentsOf: URL(fileURLWithPath: try #require(first.originalPath))) == Data([1, 2, 3]))
        #expect(FileManager.default.fileExists(atPath: second.path))
        #expect(FileManager.default.fileExists(atPath: third.path))
        if obstacle == "collision" { #expect(try Data(contentsOf: secondDestination) == Data([9])) }
        else { #expect(!FileManager.default.fileExists(atPath: secondDestination.path)) }
    }

    @Test func unsafeOrAmbiguousGroupsHaveNoBatchPlan() throws {
        let f = try RestoreFixture()
        defer { f.remove() }
        let one = try f.receipt("one"), two = try f.receipt("two")
        let destination = try #require(one.originalPath)
        #expect(BatchRestorePlan(items: []) == nil)
        #expect(BatchRestorePlan(items: [one, one]) == nil)
        let examples: [(String, Any)] = [
            ("cleanupSessionID", NSNull()), ("cleanupSessionID", "other"), ("cleanupSessionID", " "),
            ("path", one.path.uppercased()), ("path", one.path + "/child"), ("originalPath", destination + "/nested"),
            ("originalPath", destination.uppercased()), ("originalPath", one.path), ("originalPath", "../outside"),
            ("candidateID", one.candidateID), ("inode", one.inode), ("modifiedNanoseconds", NSNull()), ("owner", NSNull())
        ]
        for (key, value) in examples {
            var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(two)) as? [String: Any])
            json[key] = value
            let altered = try JSONDecoder().decode(StagedTrashItem.self, from: JSONSerialization.data(withJSONObject: json))
            #expect(BatchRestorePlan(items: [one, altered]) == nil)
        }
    }
}

private struct RestoreFixture: Sendable {
    let root: URL
    let trash: URL
    let destination: URL

    init() throws {
        // Foundation may return /var even after resolving /private/var. Use a
        // known real ancestor so every test reaches its intended safety check.
        root = URL(fileURLWithPath: "/private/tmp/TrashRestoreTests-\(UUID().uuidString)", isDirectory: true)
        try #require(root.path.hasPrefix("/private/tmp/TrashRestoreTests-"))
        trash = root.appendingPathComponent(".Trash", isDirectory: true)
        destination = root.appendingPathComponent("Original", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
    }

    func receipt(_ name: String, originalPath: String? = nil) throws -> StagedTrashItem {
        try Data([1, 2, 3]).write(to: trash.appendingPathComponent(name))
        return try receiptForExisting(name, originalPath: originalPath)
    }

    func receiptForExisting(_ name: String, originalPath: String? = nil) throws -> StagedTrashItem {
        let url = trash.appendingPathComponent(name)
        var info = stat()
        try #require(lstat(url.path, &info) == 0)
        return StagedTrashItem(
            candidateID: name, label: name, path: url.path, logicalBytes: 3,
            device: UInt64(info.st_dev), inode: UInt64(info.st_ino), owner: info.st_uid,
            modifiedNanoseconds: UInt64(info.st_mtimespec.tv_sec) * 1_000_000_000 + UInt64(info.st_mtimespec.tv_nsec),
            stagedAt: .now, originalPath: originalPath ?? destination.appendingPathComponent(name).path,
            cleanupSessionID: "fixture-session"
        )
    }

    @discardableResult
    func restore(_ item: StagedTrashItem) async throws -> TrashRestoreResult {
        try await CleanupService().restore(item, trashRoot: trash, allowedRoot: root, validateUsage: {})
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}
