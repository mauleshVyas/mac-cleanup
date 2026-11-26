//  ApplicationUninstallerTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Darwin
import Foundation
import Testing
@testable import XcodeCleanupCore

struct ApplicationUninstallerTests {
    @Test func movesOnlyTheReviewedBundleAndGuardsQuit() async throws {
        let f = try Fixture(); defer { f.dispose() }
        let support = f.base.appendingPathComponent("Documents.txt")
        try Data("keep".utf8).write(to: support)
        let candidate = try await f.candidate()
        let service = f.service(trash: { url in
            #expect(CleanupService.isMutationInProgress)
            #expect(url.path == f.app.path)
            try FileManager.default.moveItem(at: url, to: f.destination)
        })
        let review = try await service.review(candidate)
        #expect(!candidate.isActionable)
        #expect(review.id == candidate.id && review.name == "Fixture" && review.path == f.app.path)
        #expect(review.bundleIdentifier == "example.fixture" && review.bytes == candidate.bytes)
        #expect(FileManager.default.fileExists(atPath: f.app.path))
        try await service.moveToTrash(review)
        #expect(FileManager.default.fileExists(atPath: f.destination.path))
        #expect(!FileManager.default.fileExists(atPath: f.app.path))
        #expect(try Data(contentsOf: support) == Data("keep".utf8))
    }

    @Test(arguments: ["renamed bundle", "plist replaced", "executable replaced", "resource grew", "helper started", "copy started"])
    func rejectsChangeAfterReview(_ change: String) async throws {
        let f = try Fixture(); defer { f.dispose() }
        let running = RunningList()
        let service = f.service(running: { await running.apps })
        let review = try await service.review(f.candidate())
        switch change {
        case "renamed bundle":
            try FileManager.default.moveItem(at: f.app, to: f.base.appendingPathComponent("original.app"))
            try f.makeBundle()
        case "plist replaced": try f.writeInfo(id: "example.changed")
        case "executable replaced": try Data("different binary".utf8).write(to: f.executable, options: .atomic)
        case "resource grew":
            try Data(repeating: 0x2e, count: 131_072).write(to: f.app.appendingPathComponent("Contents/Resources/Blob"))
        case "helper started": await running.set([.init(bundleIdentifier: nil, path: f.app.path + "/Contents/Tools/helper")])
        case "copy started": await running.set([.init(bundleIdentifier: "EXAMPLE.FIXTURE", path: "/another/Fixture.app")])
        default: Issue.record("Unexpected test case")
        }
        await #expect(throws: ApplicationUninstallError.self) { try await service.moveToTrash(review) }
        #expect(FileManager.default.fileExists(atPath: f.app.path))
    }

    @Test(arguments: ["com.apple.fake", "COM.APPLE.Safari", "com.codex.xcode-cleanup", "com.codex.mac-cleanup.budget-fixture"])
    func protectedIdentifiersAreNeverReviewed(_ id: String) async throws {
        let f = try Fixture(); defer { f.dispose() }
        try f.writeInfo(id: id)
        let candidate = try await f.candidate()
        await #expect(throws: ApplicationUninstallError.protected) { try await f.service().review(candidate) }
    }

    @Test(arguments: ["bad package", "executable escapes", "no executable", "symlink executable", "symlink plist", "symlink bundle",
                      "nested app", "outside root", "redirected root", "vendor daemon", "vendor privileged helper", "malformed id"])
    func rejectsIndirectOrNonStandaloneBundles(_ condition: String) async throws {
        let f = try Fixture(); defer { f.dispose() }
        let fm = FileManager.default
        var url = f.app, roots = [f.root]
        switch condition {
        case "bad package": try f.writeInfo(type: "BNDL")
        case "executable escapes": try f.writeInfo(exec: "../outside")
        case "no executable": try fm.removeItem(at: f.executable)
        case "symlink executable", "symlink plist":
            let target = condition == "symlink plist" ? f.info : f.executable
            let other = f.base.appendingPathComponent("elsewhere")
            try fm.moveItem(at: target, to: other)
            try fm.createSymbolicLink(at: target, withDestinationURL: other)
        case "symlink bundle", "redirected root":
            let target = condition == "symlink bundle" ? f.app : f.root
            let other = f.base.appendingPathComponent("elsewhere")
            try fm.moveItem(at: target, to: other)
            try fm.createSymbolicLink(at: target, withDestinationURL: other)
        case "nested app", "outside root":
            let dir = (condition == "nested app" ? f.root : f.base).appendingPathComponent("Nested")
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            url = dir.appendingPathComponent("Fixture.app")
            try fm.moveItem(at: f.app, to: url)
        case "vendor daemon": try fm.createDirectory(at: f.app.appendingPathComponent("Contents/Library/LaunchDaemons"), withIntermediateDirectories: true)
        case "vendor privileged helper": try f.writeInfo(privileged: true)
        case "malformed id": try f.writeInfo(id: "/path\n")
        default: Issue.record("Unexpected test case"); roots = []
        }
        let candidate = try await f.candidate(at: url)
        let service = f.service(roots: roots)
        await #expect(throws: ApplicationUninstallError.self) { try await service.review(candidate) }
    }

    @Test(arguments: ["id", "category", "action", "risk", "fingerprint", "bytes", "inode", "owner", "mtime", "allocated bytes",
                      "noncanonical", "no identifier", "mismatched identifier"])
    func requiresExactAuditRowAndCompleteMatchingFingerprint(_ mismatch: String) async throws {
        let f = try Fixture(); defer { f.dispose() }
        let original = try await f.candidate()
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        var fingerprint = try #require(json["fingerprint"] as? [String: Any])
        switch mismatch {
        case "id": json["id"] = "installed-app:anything"
        case "category": json["category"] = "Other"
        case "action": json["action"] = "trash-path"
        case "risk": json["risk"] = "regenerable"
        case "fingerprint": json.removeValue(forKey: "fingerprint")
        case "bytes": json["bytes"] = original.bytes + 1
        case "inode": fingerprint["inode"] = 0; json["fingerprint"] = fingerprint
        case "owner": fingerprint.removeValue(forKey: "uid"); json["fingerprint"] = fingerprint
        case "mtime": fingerprint["modified_ns"] = 0; json["fingerprint"] = fingerprint
        case "allocated bytes": fingerprint["bytes"] = 1; json["fingerprint"] = fingerprint; json["bytes"] = 1
        case "noncanonical": json["path"] = f.root.path + "/./Fixture.app"
        case "no identifier": json.removeValue(forKey: "identifier")
        case "mismatched identifier": json["identifier"] = "another.bundle"
        default: Issue.record("Unexpected test case")
        }
        let bad = try JSONDecoder().decode(CleanupCandidate.self, from: JSONSerialization.data(withJSONObject: json))
        await #expect(throws: ApplicationUninstallError.self) { try await f.service().review(bad) }
    }

    @Test func inspectionOrTrashFailureNeverFallsBackToRemoval() async throws {
        let f = try Fixture(); defer { f.dispose() }
        let candidate = try await f.candidate()
        let failedScan = f.service(running: { throw ApplicationUninstallError.verificationFailed })
        await #expect(throws: ApplicationUninstallError.verificationFailed) { try await failedScan.review(candidate) }
        let protectedSigning = f.service(signing: { _ in throw ApplicationUninstallError.protected })
        await #expect(throws: ApplicationUninstallError.protected) { try await protectedSigning.review(candidate) }
        let refusedMove = f.service(trash: { _ in throw POSIXError(.EACCES) })
        let review = try await refusedMove.review(candidate)
        await #expect(throws: POSIXError.self) { try await refusedMove.moveToTrash(review) }
        #expect(FileManager.default.fileExists(atPath: f.app.path))
    }

    #if DEBUG
    @Test func neverUsesMockReviewForLiveMove() async throws {
        let f = try Fixture(); defer { f.dispose() }
        let review = ApplicationUninstallReview.fixture(candidate: try await f.candidate(), bundleIdentifier: "example.fixture")
        await #expect(throws: ApplicationUninstallError.ineligible) { try await f.service().moveToTrash(review) }
    }
    #endif
}

private actor RunningList {
    private(set) var apps: [ApplicationUninstaller.RunningApp] = []
    func set(_ next: [ApplicationUninstaller.RunningApp]) { apps = next }
}

private struct Fixture: Sendable {
    // Explicit, non-symlinked temporary root; never /Applications, ~/Applications or Trash.
    let base = URL(fileURLWithPath: "/private/tmp").appendingPathComponent("mac-cleanup-uninstall-" + UUID().uuidString)
    var root: URL { base.appendingPathComponent("Applications") }
    var app: URL { root.appendingPathComponent("Fixture.app") }
    var destination: URL { base.appendingPathComponent("Moved.app") }
    var executable: URL { app.appendingPathComponent("Contents/MacOS/Fixture") }
    var info: URL { app.appendingPathComponent("Contents/Info.plist") }

    init() throws { try makeBundle() }
    func dispose() { try? FileManager.default.removeItem(at: base) }

    func makeBundle() throws {
        try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        try writeInfo()
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    }

    func writeInfo(id: String = "example.fixture", type: String = "APPL", exec: String = "Fixture", privileged: Bool = false) throws {
        var plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundlePackageType": type, "CFBundleExecutable": exec]
        if privileged { plist["SMPrivilegedExecutables"] = ["example.helper": "requirement"] }
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: info, options: .atomic)
    }

    func candidate(at url: URL? = nil) async throws -> CleanupCandidate {
        let url = url ?? app
        let bytes = try await ApplicationUninstaller.measuredBytes(url)
        var st = stat()
        try #require(lstat(url.path, &st) == 0)
        let fp = CandidateFingerprint(device: UInt64(st.st_dev), inode: st.st_ino, owner: st.st_uid,
                                      modifiedNanoseconds: UInt64(st.st_mtimespec.tv_sec) * 1_000_000_000 + UInt64(st.st_mtimespec.tv_nsec), bytes: bytes)
        return .init(id: "installed-app:\(url.lastPathComponent):\(st.st_ino)", category: "Installed applications", label: "Fixture",
                     path: url.path, bytes: bytes, risk: .preserve, action: "report-only", reason: "", evidence: [], regenerationCost: "",
                     identifier: "example.fixture", deviceSet: nil, fingerprint: fp)
    }

    func service(roots: [URL]? = nil, running: @escaping @Sendable () async throws -> [ApplicationUninstaller.RunningApp] = { [] },
                 signing: @escaping @Sendable (URL) throws -> Void = { try ApplicationUninstaller.requireNonAppleCode($0) },
                 trash: @escaping @Sendable (URL) throws -> Void = { _ in Issue.record("Unexpected move") }) -> ApplicationUninstaller {
        ApplicationUninstaller(roots: roots ?? [root], runningApps: running, checkSigning: signing, trash: trash)
    }
}
