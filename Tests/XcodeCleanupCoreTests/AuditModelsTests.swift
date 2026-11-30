import Darwin
import Foundation
import Testing
@testable import XcodeCleanupCore

struct AuditModelsTests {
    @Test(arguments: [
        (nil, 100, nil), (20, nil, nil), (0, 0, nil), (101, 100, nil),
        (0, 100, 100), (100, 100, 0), (20, 100, 80), (.max - 1, .max, 1)
    ] as [(UInt64?, UInt64?, UInt64?)])
    func usedCapacityIsUnknownWithoutAValidPair(free: UInt64?, total: UInt64?, used: UInt64?) {
        #expect(VolumeCapacity.usedBytes(free: free, total: total) == used)
    }

    @Test func unreadableReceiptsAreNotAnEmptyTrashHistory() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let damaged = Data("{".utf8)
        try damaged.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(throws: DecodingError.self) { try StagedTrashStore.load(from: file) }
        #expect(throws: DecodingError.self) { try StagedTrashStore.save([], to: file) }
        #expect(try Data(contentsOf: file) == damaged)
    }

    @Test func missingHistoryIsEmptyAndCanBeCreated() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try StagedTrashStore.load(from: url).isEmpty)
        try StagedTrashStore.save([], to: url)
        #expect(try StagedTrashStore.load(from: url).isEmpty)
    }

    @Test func unavailableCapacityIsNotAZeroReading() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let reading = VolumeCapacity.read(at: missing)
        #expect(reading.free == nil)
        #expect(reading.total == nil)
        let result = PermanentDeleteResult(deletedPaths: [], missingPaths: [], logicalBytes: 0,
            freeBytesBefore: reading.free, freeBytesAfter: 1024, failure: nil)
        #expect(result.recoveredBytes == nil)
    }

    @Test
    func decodesCandidateAndRecommendation() throws {
        let data = Data(
            """
            {
              "id": "cocoapods:cache",
              "category": "CocoaPods cache",
              "label": "CocoaPods download cache",
              "path": "/tmp/CocoaPods",
              "bytes": 1073741824,
              "risk": "regenerable",
              "action": "trash-path",
              "reason": "Regrows on demand.",
              "evidence": ["No open handles."],
              "regeneration_cost": "Downloads again.",
              "identifier": null,
              "device_set": null,
              "fingerprint": {
                "device": 1,
                "inode": 2,
                "modified_ns": 3,
                "bytes": 1073741824
              }
            }
            """.utf8
        )

        let candidate = try JSONDecoder().decode(CleanupCandidate.self, from: data)
        #expect(candidate.isActionable)
        #expect(candidate.isRecommended)
        #expect(!candidate.isIrreversible)
        #expect(candidate.fingerprint?.inode == 2)
    }

    @Test
    func acceptsOnlyDescendantsOfUserTrash() {
        let trash = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".Trash")
            .appendingPathComponent("ApprovedCandidate")
            .path

        #expect(CleanupService.isSafeTrashPath(trash))
        #expect(!CleanupService.isSafeTrashPath(trash + "/nested"))
        #expect(!CleanupService.isSafeTrashPath(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents").path))
        #expect(!CleanupService.isSafeTrashPath(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path))
    }

    @Test
    func selectAllExcludesPreserveCandidates() throws {
        let data = Data(
            """
            [
              {
                "id": "mobilebuildmcp:test-products:workspace",
                "category": "MobileBuildMCP test products",
                "label": "Completed test products",
                "path": "/tmp/test-products",
                "bytes": 1024,
                "risk": "regenerable",
                "action": "trash-path",
                "reason": "Completed.",
                "evidence": [],
                "regeneration_cost": "Rebuild.",
                "identifier": null,
                "device_set": null,
                "fingerprint": null
              },
              {
                "id": "runtime-stale:123",
                "category": "Stale simulator runtime",
                "label": "iOS runtime",
                "path": null,
                "bytes": 2048,
                "risk": "destructive",
                "action": "simctl-runtime-delete",
                "reason": "Superseded.",
                "evidence": [],
                "regeneration_cost": "Download again.",
                "identifier": "123",
                "device_set": null,
                "fingerprint": null
              },
              {
                "id": "codex:preserve:sessions",
                "category": "Protected Codex data",
                "label": "Codex conversations",
                "path": "/tmp/sessions",
                "bytes": 4096,
                "risk": "preserve",
                "action": "report-only",
                "reason": "User data.",
                "evidence": [],
                "regeneration_cost": "Permanent loss.",
                "identifier": null,
                "device_set": null,
                "fingerprint": null
              }
            ]
            """.utf8
        )

        let candidates = try JSONDecoder().decode([CleanupCandidate].self, from: data)
        let selected = CleanupSelection.actionableIDs(in: candidates)

        #expect(selected == Set([
            "mobilebuildmcp:test-products:workspace",
            "runtime-stale:123"
        ]))
        #expect(!selected.contains("codex:preserve:sessions"))
    }

    @Test
    func classifiesWholeMacCandidatesIntoStableAreas() throws {
        func candidate(id: String, category: String) throws -> CleanupCandidate {
            let data = Data(
                """
                {
                  "id": "\(id)",
                  "category": "\(category)",
                  "label": "Example",
                  "path": "/tmp/example",
                  "bytes": 1024,
                  "risk": "preserve",
                  "action": "report-only",
                  "reason": "Review.",
                  "evidence": [],
                  "regeneration_cost": "None.",
                  "identifier": null,
                  "device_set": null,
                  "fingerprint": null
                }
                """.utf8
            )
            return try JSONDecoder().decode(CleanupCandidate.self, from: data)
        }

        #expect(try candidate(id: "large-file:1:2", category: "Large files").area == .largeFiles)
        #expect(try candidate(id: "installed-app:Demo:2", category: "Installed applications").area == .applications)
        #expect(try candidate(id: "app-support:Demo:2", category: "Application support").area == .systemData)
        #expect(try candidate(id: "cache:npm", category: "Developer cache").area == .caches)
        #expect(try candidate(id: "user-log:Demo:2", category: "Application logs").area == .logs)
        #expect(try candidate(id: "mobilebuildmcp:test-products:demo", category: "MobileBuildMCP test products").area == .developer)
    }

    @Test
    func reviewSeparatesTrashFromSimulatorDeletionAndRequiresExplicitSimulatorApproval() throws {
        let auditURL = URL(fileURLWithPath: "/tmp/scan/audit.json")
        let trash = reviewCandidate(action: "trash-path")
        let simulator = reviewCandidate(action: "simctl-runtime-delete")
        let candidates = [trash, simulator]
        let review = try #require(CleanupReview(auditURL: auditURL, candidates: candidates))

        #expect(review.trashCandidates == [trash])
        #expect(review.irreversibleCandidates == [simulator])
        #expect(review.bytes == trash.bytes + simulator.bytes)
        #expect(review.approvedIDs(auditURL: auditURL, candidates: candidates, allowIrreversible: false) == nil)
        #expect(review.approvedIDs(auditURL: auditURL, candidates: candidates, allowIrreversible: true) == candidates.map(\.id))
    }

    @Test
    func trashReviewOnlyAuthorizesItsOriginalAuditAndSelection() throws {
        let auditURL = URL(fileURLWithPath: "/tmp/scan/audit.json")
        let candidate = reviewCandidate(action: "trash-path")
        let review = try #require(CleanupReview(auditURL: auditURL, candidates: [candidate]))

        #expect(review.approvedIDs(auditURL: auditURL, candidates: [candidate], allowIrreversible: false) == [candidate.id])
        #expect(review.approvedIDs(auditURL: auditURL, candidates: [], allowIrreversible: true) == nil)
        #expect(review.approvedIDs(auditURL: auditURL, candidates: [reviewCandidate(action: "trash-path", bytes: 2048)], allowIrreversible: true) == nil)
        #expect(review.approvedIDs(auditURL: auditURL.deletingLastPathComponent(), candidates: [candidate], allowIrreversible: true) == nil)
    }

    @Test
    func reviewRejectsEmptyAndProtectedSelections() {
        let auditURL = URL(fileURLWithPath: "/tmp/scan/audit.json")
        #expect(CleanupReview(auditURL: auditURL, candidates: []) == nil)
        #expect(CleanupReview(auditURL: auditURL, candidates: [reviewCandidate(action: "report-only")]) == nil)
    }

    @Test
    func quickReviewOnlyAuthorizesFingerprintedRebuildableTrashPaths() throws {
        let auditURL = URL(fileURLWithPath: "/tmp/scan/audit.json")
        let safe = reviewCandidate(action: "trash-path", hasFingerprint: true)
        let excluded = [
            reviewCandidate(action: "trash-path"),
            reviewCandidate(action: "trash-path", path: nil, hasFingerprint: true),
            reviewCandidate(action: "trash-path", risk: .destructive, hasFingerprint: true),
            reviewCandidate(action: "report-only"),
            reviewCandidate(action: "simctl-delete-device", hasFingerprint: true),
            reviewCandidate(action: "simctl-runtime-delete", hasFingerprint: true)
        ]

        #expect(CleanupReview.recommended(auditURL: auditURL, candidates: excluded) == nil)
        let review = try #require(CleanupReview.recommended(auditURL: auditURL, candidates: excluded + [safe]))
        #expect(review.isRecommendedOnly)
        #expect(review.candidates == [safe])
        #expect(review.irreversibleCandidates.isEmpty)
        #expect(review.approvedIDs(auditURL: auditURL, candidates: [safe], allowIrreversible: false) == [safe.id])
        #expect(review.approvedIDs(auditURL: auditURL, candidates: [safe], allowIrreversible: true) == nil)
        #expect(review.approvedIDs(auditURL: auditURL, candidates: [safe, excluded[3]], allowIrreversible: false) == nil)
        #expect(review.approvedIDs(auditURL: auditURL.deletingLastPathComponent(), candidates: [safe], allowIrreversible: false) == nil)
    }

    @Test
    func aNewTrashReceiptReplacesAnOlderReceiptAtTheSamePath() {
        let old = StagedTrashItem(candidateID: "old", label: "Old", path: "/fixture/one",
                                  logicalBytes: 1, device: 1, inode: 1, owner: nil,
                                  modifiedNanoseconds: nil, stagedAt: .distantPast)
        let new = StagedTrashItem(candidateID: "new", label: "New", path: old.path,
                                  logicalBytes: 1, device: 1, inode: 2, owner: nil,
                                  modifiedNanoseconds: nil, stagedAt: .now)
        #expect(StagedTrashStore.merging([old], with: [new]) == [new])
    }

    @Test func checkedParentCannotRemoveAnUncheckedChild() throws {
        let parent = reviewCandidate(action: "trash-path", path: "/tmp/Cache")
        let child = reviewCandidate(action: "trash-path", path: "/tmp/cache/keep", id: "nested")
        let sibling = reviewCandidate(action: "trash-path", path: "/tmp/cache-old", id: "neighbor")
        let review = try #require(CleanupReview(auditURL: URL(fileURLWithPath: "/tmp/audit"), candidates: [parent, child, sibling]))
        #expect(review.checkedItems([parent.id]) == nil)
        #expect(review.checkedItems([sibling.id])?.candidates == [sibling])
        #expect(review.checkedItems([child.id, parent.id])?.candidates == [parent, child])
    }

    @Test
    func permanentDeletionReportsOnlyCompletedRemovalsAfterLaterFailure() async throws {
        let root = try makeFixtureDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try stagedFixture("first", root: root)
        let second = try stagedFixture("second", root: root)
        let third = try stagedFixture("third", root: root)
        let result = try await CleanupService().permanentlyDelete([first, second, third], trashRoot: root) { path in
            if path == second.path { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.removeItem(atPath: path)
        }
        #expect(result.deletedPaths == [first.path])
        #expect(result.failure?.contains(second.path) == true)
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(FileManager.default.fileExists(atPath: second.path))
        #expect(FileManager.default.fileExists(atPath: third.path))
    }

    @Test
    func oversizedReceiptDoesNotInterruptConfirmedDeletions() async throws {
        let root = try makeFixtureDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try stagedFixture("large", root: root, logicalBytes: .max)
        let second = try stagedFixture("small", root: root)
        let result = try await CleanupService().permanentlyDelete([first, second], trashRoot: root) { path in
            try FileManager.default.removeItem(atPath: path)
        }
        #expect(result.deletedPaths == [first.path, second.path])
        #expect(result.logicalBytes == nil && result.failure == nil)
    }

    @Test
    func permanentDeletionRejectsRedirectedRootAndChangedStagedItem() async throws {
        let root = try makeFixtureDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = try stagedFixture("one", root: root)
        let redirect = root.appendingPathComponent("Redirect")
        try FileManager.default.createSymbolicLink(at: redirect, withDestinationURL: root)
        let changedURL = URL(fileURLWithPath: target.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: target.path)
        let service = CleanupService()
        for trashRoot in [redirect, root] {
            await #expect(throws: CleanupServiceError.self) {
                try await service.permanentlyDelete([target], trashRoot: trashRoot) { path in
                    Issue.record("Unexpected removal of \(path)")
                }
            }
        }
        #expect(FileManager.default.fileExists(atPath: changedURL.path))
    }

    private func makeFixtureDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("MacCleanupTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func stagedFixture(_ name: String, root: URL, logicalBytes: UInt64 = 1) throws -> StagedTrashItem {
        let url = root.appendingPathComponent(name)
        try Data([1]).write(to: url)
        var info = stat()
        try #require(lstat(url.path, &info) == 0)
        return StagedTrashItem(
            candidateID: name, label: name, path: url.path, logicalBytes: logicalBytes,
            device: UInt64(info.st_dev), inode: info.st_ino, owner: info.st_uid,
            modifiedNanoseconds: UInt64(info.st_mtimespec.tv_sec) * 1_000_000_000
                + UInt64(info.st_mtimespec.tv_nsec),
            stagedAt: .now
        )
    }

    private func reviewCandidate(
        action: String,
        bytes: UInt64 = 1024,
        path: String? = "/tmp/fixture",
        risk: CandidateRisk? = nil,
        hasFingerprint: Bool = false,
        id: String? = nil
    ) -> CleanupCandidate {
        let fingerprint = CandidateFingerprint(device: 1, inode: 2, owner: 3, modifiedNanoseconds: 4, bytes: bytes)
        return CleanupCandidate(
            id: id ?? action, category: "Review fixture", label: "Review fixture",
            path: path, bytes: bytes, risk: risk ?? (action == "report-only" ? .preserve : .regenerable),
            action: action, reason: "Fixture", evidence: [], regenerationCost: "None",
            identifier: nil, deviceSet: nil, fingerprint: hasFingerprint ? fingerprint : nil
        )
    }
}
