//  ApplicationUninstaller.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import AppKit
import Darwin
import Security

/// A separate single-bundle operation. Installed-app rows never enter bulk cleanup.
public protocol ApplicationUninstalling: Sendable {
    func review(_ candidate: CleanupCandidate, excludedPaths: [String]) async throws -> ApplicationUninstallReview
    func moveToTrash(_ review: ApplicationUninstallReview, selectedLeftoverIDs: Set<String>) async throws -> ApplicationUninstallOutcome
}

public extension ApplicationUninstalling {
    func review(_ candidate: CleanupCandidate) async throws -> ApplicationUninstallReview {
        try await review(candidate, excludedPaths: [])
    }

    func moveToTrash(_ review: ApplicationUninstallReview) async throws {
        _ = try await moveToTrash(review, selectedLeftoverIDs: [])
    }
}

public struct ApplicationUninstallOutcome: Equatable, Sendable {
    public let movedLeftoverPaths: [String]
    /// Only selected paths whose move was not confirmed, never unselected paths.
    public let keptLeftoverPaths: [String]

    public init(movedLeftoverPaths: [String] = [], keptLeftoverPaths: [String] = []) {
        self.movedLeftoverPaths = movedLeftoverPaths
        self.keptLeftoverPaths = keptLeftoverPaths
    }
}

public struct ApplicationUninstallReview: Identifiable, Equatable, Sendable {
    public var id: String { candidate.id }
    public let name: String
    public let path: String
    public let bundleIdentifier: String
    public let leftovers: [ApplicationLeftover]
    public let leftoverScanIncomplete: Bool
    public var bytes: UInt64 { candidate.bytes }
    fileprivate let candidate: CleanupCandidate
    fileprivate let identity: BundleIdentity?
    fileprivate let excludedPaths: [String]

    #if DEBUG
    /// For the fixture UI and test spies only. A live uninstaller cannot use this review.
    static func fixture(candidate: CleanupCandidate, bundleIdentifier: String, leftovers: [ApplicationLeftover] = [],
                        leftoverScanIncomplete: Bool = false) -> Self {
        Self(name: candidate.label, path: candidate.path ?? "", bundleIdentifier: bundleIdentifier,
             leftovers: leftovers, leftoverScanIncomplete: leftoverScanIncomplete, candidate: candidate,
             identity: nil, excludedPaths: [])
    }
    #endif
}

enum ApplicationUninstallError: LocalizedError, Equatable {
    case ineligible, changed, protected, running, verificationFailed, moveNotConfirmed

    var errorDescription: String? {
        switch self {
        case .ineligible: CoreStrings.ApplicationUninstall.ineligible
        case .changed: CoreStrings.ApplicationUninstall.changed
        case .protected: CoreStrings.ApplicationUninstall.protected
        case .running: CoreStrings.ApplicationUninstall.running
        case .verificationFailed: CoreStrings.ApplicationUninstall.verificationFailed
        case .moveNotConfirmed: CoreStrings.ApplicationUninstall.moveNotConfirmed
        }
    }
}

public struct ApplicationUninstaller: ApplicationUninstalling {
    struct RunningApp: Sendable {
        let bundleIdentifier: String?
        let path: String?
    }

    private let roots: [URL]
    private let library: URL
    private let runningApps: @Sendable () async throws -> [RunningApp]
    private let checkUnused: @Sendable (URL, ApplicationLeftoverKind) async throws -> Void
    private let checkSigning: @Sendable (URL) throws -> Void
    private let trash: @Sendable (URL) throws -> Void

    public init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.init(roots: [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")],
                  library: home.appendingPathComponent("Library"),
                  runningApps: { try await Self.runningInventory() },
                  checkUnused: { try await Self.requireUnused($0, kind: $1) },
                  checkSigning: { try Self.requireNonAppleCode($0) },
                  trash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) })
    }

    init(roots: [URL], library: URL, runningApps: @escaping @Sendable () async throws -> [RunningApp],
         checkUnused: @escaping @Sendable (URL, ApplicationLeftoverKind) async throws -> Void,
         checkSigning: @escaping @Sendable (URL) throws -> Void, trash: @escaping @Sendable (URL) throws -> Void) {
        self.roots = roots
        self.library = library
        self.runningApps = runningApps
        self.checkUnused = checkUnused
        self.checkSigning = checkSigning
        self.trash = trash
    }

    /// Captures both the scanner fingerprint and the app's executable/plist identities without executing any bundle code.
    public func review(_ candidate: CleanupCandidate, excludedPaths: [String]) async throws -> ApplicationUninstallReview {
        guard let path = candidate.path, !ApplicationLeftoverInspector.excluded(path, by: excludedPaths) else {
            throw ApplicationUninstallError.ineligible
        }
        let (url, identity) = try await inspect(candidate, reviewing: nil)
        let inspector = ApplicationLeftoverInspector(library: library, bundleID: identity.identifier)
        var scan = try inspector.discover(excludedPaths: excludedPaths)
        if !scan.items.isEmpty, !inspector.uniqueInstallation(in: roots, ignoring: url) {
            scan = ([], true)
        }
        try Task.checkCancellation()
        return ApplicationUninstallReview(name: url.deletingPathExtension().lastPathComponent, path: url.path,
                                          bundleIdentifier: identity.identifier, leftovers: scan.items, leftoverScanIncomplete: scan.incomplete,
                                          candidate: candidate, identity: identity, excludedPaths: excludedPaths)
    }

    /// The bundle moves first; independent leftover refusals never obscure that success.
    public func moveToTrash(_ review: ApplicationUninstallReview, selectedLeftoverIDs: Set<String>) async throws -> ApplicationUninstallOutcome {
        guard let approved = review.identity, selectedLeftoverIDs.isSubset(of: review.leftovers.map(\.id)),
              !ApplicationLeftoverInspector.excluded(review.path, by: review.excludedPaths) else { throw ApplicationUninstallError.ineligible }
        return try await CleanupService.withMutationGuard {
            let (url, _) = try await inspect(review.candidate, reviewing: approved)
            try Task.checkCancellation()
            try trash(url)
            guard Self.absent(url) else { throw ApplicationUninstallError.moveNotConfirmed }
            let inspector = ApplicationLeftoverInspector(library: library, bundleID: approved.identifier)
            var moved: [String] = [], kept: [String] = []
            for item in review.leftovers where selectedLeftoverIDs.contains(item.id) {
                do {
                    try Task.checkCancellation()
                    let target = inspector.target(for: item.kind)
                    guard item.path.utf8.elementsEqual(target.path.utf8),
                          !ApplicationLeftoverInspector.excluded(item.path, by: review.excludedPaths),
                          try inspector.matches(item) else { throw ApplicationUninstallError.changed }
                    try await checkUnused(target, item.kind)
                    try await requireStopped(identifier: approved.identifier, path: url.path)
                    guard inspector.uniqueInstallation(in: roots, ignoring: nil),
                          try inspector.matches(item) else { throw ApplicationUninstallError.changed }
                    try Task.checkCancellation()
                    try trash(target)
                    guard Self.absent(target) else { throw ApplicationUninstallError.moveNotConfirmed }
                    moved.append(item.path)
                } catch { kept.append(item.path) }
            }
            return ApplicationUninstallOutcome(movedLeftoverPaths: moved, keptLeftoverPaths: kept)
        }
    }

    private static func absent(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) != 0 && errno == ENOENT
    }

    private static func requireUnused(_ url: URL, kind: ApplicationLeftoverKind) async throws {
        // Limit the query to the selected file/tree. lsof uses status 1 and no output
        // for a clean no-match; a PID, warning, permission failure or timeout vetoes the move.
        let args = ["-n", "-P", "-Fp"] + (kind == .preferences ? [url.path] : ["+D", url.path])
        let output = try await CleanupService().inspectionOutput("/usr/sbin/lsof", args, timeout: 15, acceptedExitStatuses: [0, 1])
        guard output.isEmpty else { throw ApplicationUninstallError.verificationFailed }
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
        try await requireStopped(identifier: before.identifier, path: path)
        try Task.checkCancellation()
        // The size and process checks can take time. Repeat the cheap filesystem checks
        // after their final suspension, as close to the native, path-based Trash call as possible.
        guard try BundleIdentity(url, audit: fp) == before else { throw ApplicationUninstallError.changed }
        return (url, before)
    }

    private func requireStopped(identifier: String, path: String) async throws {
        let processes = try await runningApps()
        let target = path.lowercased()
        for process in processes {
            if process.bundleIdentifier?.caseInsensitiveCompare(identifier) == .orderedSame { throw ApplicationUninstallError.running }
            if let processPath = process.path?.lowercased(), processPath == target || processPath.hasPrefix(target + "/") {
                throw ApplicationUninstallError.running
            }
        }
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
