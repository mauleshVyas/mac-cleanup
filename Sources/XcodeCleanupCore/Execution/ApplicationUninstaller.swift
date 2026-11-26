//  ApplicationUninstaller.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import AppKit
import Darwin
import Security

/// A separate single-bundle operation. Installed-app rows never enter bulk cleanup.
public protocol ApplicationUninstalling: Sendable {
    func review(_ candidate: CleanupCandidate) async throws -> ApplicationUninstallReview
    func moveToTrash(_ review: ApplicationUninstallReview) async throws
}

public struct ApplicationUninstallReview: Identifiable, Equatable, Sendable {
    public var id: String { candidate.id }
    public let name: String
    public let path: String
    public let bundleIdentifier: String
    public var bytes: UInt64 { candidate.bytes }
    fileprivate let candidate: CleanupCandidate
    fileprivate let identity: BundleIdentity?

    #if DEBUG
    /// For the fixture UI and test spies only. A live uninstaller cannot use this review.
    static func fixture(candidate: CleanupCandidate, bundleIdentifier: String) -> Self {
        Self(name: candidate.label, path: candidate.path ?? "", bundleIdentifier: bundleIdentifier,
             candidate: candidate, identity: nil)
    }
    #endif
}

enum ApplicationUninstallError: LocalizedError, Equatable {
    case ineligible, changed, protected, running, verificationFailed

    var errorDescription: String? {
        switch self {
        case .ineligible: CoreStrings.ApplicationUninstall.ineligible
        case .changed: CoreStrings.ApplicationUninstall.changed
        case .protected: CoreStrings.ApplicationUninstall.protected
        case .running: CoreStrings.ApplicationUninstall.running
        case .verificationFailed: CoreStrings.ApplicationUninstall.verificationFailed
        }
    }
}

public struct ApplicationUninstaller: ApplicationUninstalling {
    struct RunningApp: Sendable {
        let bundleIdentifier: String?
        let path: String?
    }

    private let roots: [URL]
    private let runningApps: @Sendable () async throws -> [RunningApp]
    private let checkSigning: @Sendable (URL) throws -> Void
    private let trash: @Sendable (URL) throws -> Void

    public init() {
        self.init(roots: [URL(fileURLWithPath: "/Applications"),
                          FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")],
                  runningApps: { try await Self.runningInventory() },
                  checkSigning: { try Self.requireNonAppleCode($0) },
                  trash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) })
    }

    init(roots: [URL], runningApps: @escaping @Sendable () async throws -> [RunningApp],
         checkSigning: @escaping @Sendable (URL) throws -> Void, trash: @escaping @Sendable (URL) throws -> Void) {
        self.roots = roots
        self.runningApps = runningApps
        self.checkSigning = checkSigning
        self.trash = trash
    }

    /// Captures both the scanner fingerprint and the app's executable/plist identities without executing any bundle code.
    public func review(_ candidate: CleanupCandidate) async throws -> ApplicationUninstallReview {
        let (url, identity) = try await inspect(candidate, reviewing: nil)
        return ApplicationUninstallReview(name: url.deletingPathExtension().lastPathComponent, path: url.path,
                                          bundleIdentifier: identity.identifier, candidate: candidate, identity: identity)
    }

    /// Nothing outside the bundle is a target. There is no permanent or privileged fallback.
    public func moveToTrash(_ review: ApplicationUninstallReview) async throws {
        guard let approved = review.identity else { throw ApplicationUninstallError.ineligible }
        try await CleanupService.withMutationGuard {
            let (url, _) = try await inspect(review.candidate, reviewing: approved)
            try Task.checkCancellation()
            try trash(url)
        }
    }

    private func inspect(_ candidate: CleanupCandidate, reviewing approved: BundleIdentity?) async throws -> (URL, BundleIdentity) {
        try Task.checkCancellation()
        guard candidate.risk == .preserve, candidate.action == "report-only", candidate.category == "Installed applications",
              let path = candidate.path, AuditPathClaim(path)?.isCanonical == true,
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              let fp = candidate.fingerprint, fp.inode != 0, fp.owner != nil, fp.bytes == candidate.bytes, fp.bytes > 0 else {
            throw ApplicationUninstallError.ineligible
        }
        let url = URL(fileURLWithPath: path), name = url.lastPathComponent
        guard url.pathExtension.lowercased() == "app",
              roots.contains(where: { $0.path.utf8.elementsEqual(url.deletingLastPathComponent().path.utf8) }),
              candidate.id.utf8.elementsEqual("installed-app:\(name):\(fp.inode)".utf8) else {
            throw ApplicationUninstallError.ineligible
        }
        guard !name.lowercased().hasPrefix("xcode"), name.lowercased() != "mac cleanup.app",
              Bundle.main.bundleURL.path.caseInsensitiveCompare(path) != .orderedSame else { throw ApplicationUninstallError.protected }
        let before = try BundleIdentity(url, audit: fp)
        guard let identifier = candidate.identifier, identifier.utf8.elementsEqual(before.identifier.utf8) else {
            throw ApplicationUninstallError.changed
        }
        if let approved, approved != before { throw ApplicationUninstallError.changed }
        try checkSigning(url)
        let bytes = try await Self.measuredBytes(url)
        guard bytes == fp.bytes else { throw ApplicationUninstallError.changed }
        let processes = try await runningApps()
        let target = path.lowercased()
        for process in processes {
            if process.bundleIdentifier?.caseInsensitiveCompare(before.identifier) == .orderedSame { throw ApplicationUninstallError.running }
            if let processPath = process.path?.lowercased(), processPath == target || processPath.hasPrefix(target + "/") {
                throw ApplicationUninstallError.running
            }
        }
        try Task.checkCancellation()
        // The size and process checks can take time. Repeat the cheap filesystem checks
        // after their final suspension, as close to the native, path-based Trash call as possible.
        guard try BundleIdentity(url, audit: fp) == before else { throw ApplicationUninstallError.changed }
        return (url, before)
    }

    /// Match the scanner's allocated-byte measurement, not a logical FileManager-enumerated size.
    static func measuredBytes(_ url: URL) async throws -> UInt64 {
        guard let output = try? await CleanupService().inspectionOutput("/usr/bin/du", ["-sk", url.path], timeout: 120) else {
            throw ApplicationUninstallError.verificationFailed
        }
        let fields = output.trimmingCharacters(in: .newlines).split(separator: "\t", maxSplits: 1)
        guard fields.count == 2, fields[1].utf8.elementsEqual(url.path.utf8),
              let blocks = UInt64(fields[0]), blocks <= UInt64.max / 1024 else { throw ApplicationUninstallError.verificationFailed }
        return blocks * 1024
    }

    private static func runningInventory() async throws -> [RunningApp] {
        // NSWorkspace supplies bundle IDs (including another running copy). ps also sees
        // background helper executables that Launch Services does not register as apps.
        guard let output = try? await CleanupService().inspectionOutput("/bin/ps", ["-wwaxo", "comm="], timeout: 15),
              output.split(separator: "\n").contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("/") }) else {
            throw ApplicationUninstallError.verificationFailed
        }
        var inventory = output.split(separator: "\n").map {
            RunningApp(bundleIdentifier: nil, path: $0.trimmingCharacters(in: .whitespaces))
        }
        inventory += await MainActor.run {
            NSWorkspace.shared.runningApplications.map {
                RunningApp(bundleIdentifier: $0.bundleIdentifier, path: ($0.bundleURL ?? $0.executableURL)?.path)
            }
        }
        return inventory
    }

    /// "anchor apple" identifies Apple's own code; "anchor apple generic" would also match third-party Developer IDs.
    static func requireNonAppleCode(_ url: URL) throws {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess,
              let requirement else { throw ApplicationUninstallError.verificationFailed }
        let status = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSBasicValidateOnly), requirement)
        switch status {
        case errSecSuccess: throw ApplicationUninstallError.protected
        case errSecCSReqFailed, errSecCSUnsigned: break
        default: throw ApplicationUninstallError.verificationFailed
        }
    }
}

private struct BundleIdentity: Equatable, Sendable {
    let root: Node
    let bundle: Node
    let plist: Node
    let executable: Node
    let identifier: String

    init(_ url: URL, audit fp: CandidateFingerprint) throws {
        let rootURL = url.deletingLastPathComponent()
        var ancestor = rootURL
        while ancestor.path != "/" {
            _ = try Node(ancestor, type: S_IFDIR)
            ancestor.deleteLastPathComponent()
        }
        root = try Node(rootURL, type: S_IFDIR)
        bundle = try Node(url, type: S_IFDIR)
        guard bundle.device == fp.device, bundle.inode == fp.inode, bundle.mtime == fp.modifiedNanoseconds,
              bundle.owner == fp.owner else { throw ApplicationUninstallError.changed }
        guard bundle.device == root.device, [0, getuid()].contains(bundle.owner) else { throw ApplicationUninstallError.ineligible }
        guard !bundle.removalRestricted else { throw ApplicationUninstallError.protected }
        let contents = url.appendingPathComponent("Contents")
        _ = try Node(contents, type: S_IFDIR)
        let plistURL = contents.appendingPathComponent("Info.plist")
        plist = try Node(plistURL, type: S_IFREG)
        guard plist.size > 0, plist.size <= 4 * 1024 * 1024,
              let data = try? Data(contentsOf: plistURL),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundlePackageType"] as? String == "APPL", let id = info["CFBundleIdentifier"] as? String,
              id.range(of: #"^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil,
              !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              let exec = info["CFBundleExecutable"] as? String, !exec.isEmpty, exec != ".", exec != "..", !exec.contains("/"),
              !exec.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw ApplicationUninstallError.ineligible }
        identifier = id
        let protectedIDs = ["com.apple", "com.codex.xcode-cleanup", "com.codex.mac-cleanup.budget-fixture", Bundle.main.bundleIdentifier]
        guard !id.lowercased().hasPrefix("com.apple."), !protectedIDs.contains(where: { $0?.caseInsensitiveCompare(id) == .orderedSame }),
              info["SMPrivilegedExecutables"] == nil else { throw ApplicationUninstallError.protected }
        for marker in ["Library/LaunchDaemons", "Library/LaunchAgents", "Library/SystemExtensions", "Library/LaunchServices"] {
            var info = stat()
            if lstat(contents.appendingPathComponent(marker).path, &info) == 0 { throw ApplicationUninstallError.protected }
            guard errno == ENOENT else { throw ApplicationUninstallError.verificationFailed }
        }
        let macOS = contents.appendingPathComponent("MacOS")
        _ = try Node(macOS, type: S_IFDIR)
        executable = try Node(macOS.appendingPathComponent(exec), type: S_IFREG)
        guard executable.executable, executable.size > 0 else { throw ApplicationUninstallError.ineligible }
    }
}

private struct Node: Equatable, Sendable {
    let device: UInt64, inode: UInt64, mtime: UInt64
    let owner: UInt32, size: Int64, executable: Bool, removalRestricted: Bool
    let changeSeconds: Int, changeNanoseconds: Int
    init(_ url: URL, type: mode_t) throws {
        var st = stat()
        guard lstat(url.path, &st) == 0, st.st_mode & S_IFMT == type,
              (try? url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == false,
              st.st_mtimespec.tv_sec >= 0, st.st_mtimespec.tv_sec < Int(UInt64.max / 1_000_000_000) else {
            throw ApplicationUninstallError.ineligible
        }
        device = UInt64(UInt32(bitPattern: st.st_dev)); inode = st.st_ino
        owner = st.st_uid; size = st.st_size; executable = st.st_mode & 0o111 != 0
        removalRestricted = st.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE | SF_RESTRICTED | SF_NOUNLINK) != 0
        mtime = UInt64(st.st_mtimespec.tv_sec) * 1_000_000_000 + UInt64(st.st_mtimespec.tv_nsec)
        changeSeconds = st.st_ctimespec.tv_sec; changeNanoseconds = st.st_ctimespec.tv_nsec
    }
}
