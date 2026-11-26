import Darwin
import Foundation

public enum CleanupServiceError: LocalizedError {
    case missingBundledEngine
    case missingPython
    case commandFailed(String)
    case invalidAudit
    case unsafeTrashPath(String)
    case identityChanged(String)
    case invalidProjectPolicies

    public var errorDescription: String? {
        switch self {
        case .missingBundledEngine:
            "The bundled cleanup engine is missing. Reinstall the app."
        case .missingPython:
            "Python 3 is unavailable. Install Xcode Command Line Tools and try again."
        case .commandFailed(let message):
            message
        case .invalidAudit:
            "The audit result could not be read. Run a new scan."
        case .unsafeTrashPath(let path):
            "Refusing permanent deletion outside Trash: \(path)"
        case .identityChanged(let path):
            "The staged item changed identity and was not deleted: \(path)"
        case .invalidProjectPolicies:
            CoreStrings.invalidProjectPolicies
        }
    }
}

public enum TrashRestoreError: LocalizedError, Equatable {
    case invalidBatch
    case unknownOriginalLocation
    case unsafeDestination(String)
    case unsafeTrash(String)
    case identityChanged(String)
    case destinationExists(String)
    case usageCheckUnavailable
    case developmentToolsRunning
    case itemInUse(String)
    case moveFailed(String, Int32)

    public var errorDescription: String? {
        switch self {
        case .invalidBatch: CoreStrings.Restore.invalidBatch
        case .unknownOriginalLocation: CoreStrings.Restore.unknownOriginalLocation
        case .unsafeDestination(let path): CoreStrings.Restore.unsafeDestination(path)
        case .unsafeTrash(let path): CoreStrings.Restore.unsafeTrash(path)
        case .identityChanged(let path): CoreStrings.Restore.changedItem(path)
        case .destinationExists(let path): CoreStrings.Restore.destinationExists(path)
        case .usageCheckUnavailable: CoreStrings.Restore.unavailableUsageCheck
        case .developmentToolsRunning: CoreStrings.Restore.developmentToolsRunning
        case .itemInUse(let path): CoreStrings.Restore.itemInUse(path)
        case .moveFailed(let path, let code):
            CoreStrings.Restore.moveFailed(path, reason: String(cString: strerror(code)))
        }
    }
}

public struct CleanupService: Sendable {
    public init() {}

    public static func terminateRunningProcesses() {
        ScanProcessRunner.cancelAll()
        CleanupProcessRegistry.shared.terminateAll()
    }

    public static var isMutationInProgress: Bool {
        CleanupProcessRegistry.shared.isMutationInProgress
    }

    /// Keep Quit from interrupting another explicitly confirmed, native move operation.
    static func withMutationGuard<T>(_ operation: () async throws -> T) async rethrows -> T {
        CleanupProcessRegistry.shared.beginMutation()
        defer { CleanupProcessRegistry.shared.endMutation() }
        return try await operation()
    }

    public func audit(
        scanRoots: [URL], preferences: CleanupPreferences = CleanupPreferences(), requireIdle: Bool = false,
        progress: @escaping @Sendable (ScanStage) -> Void = { _ in }
    ) async throws -> AuditSession {
        guard preferences.invalidProjectPolicyIDs.isEmpty else { throw CleanupServiceError.invalidProjectPolicies }
        try Task.checkCancellation()
        let directoryURL = try makeAuditDirectory()
        let engineURL = try engineURL
        var arguments = [engineURL.path, "audit", "--output-dir", directoryURL.path, "--progress"]
        arguments += preferences.auditArguments
        if requireIdle { arguments.append("--require-idle") }
        for root in scanRoots where FileManager.default.fileExists(atPath: root.path) {
            arguments.append(contentsOf: ["--scan-root", root.path])
        }

        _ = try await ScanProcessRunner.run(executable: try pythonURL(), arguments: arguments, progress: progress)
        try Task.checkCancellation()

        let auditURL = directoryURL.appendingPathComponent("audit.json")
        let reportURL = directoryURL.appendingPathComponent("report.md")
        guard let data = try? Data(contentsOf: auditURL),
              let payload = try? JSONDecoder().decode(AuditPayload.self, from: data) else {
            throw CleanupServiceError.invalidAudit
        }

        try Task.checkCancellation()
        let capacity = VolumeCapacity.read()
        return AuditSession(
            payload: payload,
            directoryURL: directoryURL,
            auditURL: auditURL,
            reportURL: reportURL,
            freeBytes: capacity.free,
            totalBytes: capacity.total
        )
    }

    public func recheck(_ issue: ScanIssue, preferences: CleanupPreferences,
                        progress: @escaping @Sendable (ScanStage) -> Void = { _ in }) async throws -> ScanRecheck {
        guard preferences.invalidProjectPolicyIDs.isEmpty else { throw CleanupServiceError.invalidProjectPolicies }
        guard issue.canRecheck else { throw CleanupServiceError.invalidAudit }
        try Task.checkCancellation()
        let directory = try makeAuditDirectory()
        var arguments = [try engineURL.path, "audit", "--output-dir", directory.path,
                         "--progress", "--recheck-group", issue.group]
        arguments += preferences.auditArguments
        if ["access", "paths"].contains(issue.group), let path = issue.path { arguments += ["--recheck-path", path] }
        _ = try await ScanProcessRunner.run(executable: try pythonURL(), arguments: arguments, progress: progress)
        try Task.checkCancellation()
        let result = try JSONDecoder().decode(ScanRecheck.self, from: Data(contentsOf: directory.appendingPathComponent("audit.json")))
        guard result.recheck && result.group == issue.group else { throw CleanupServiceError.invalidAudit }
        return result
    }

    public func apply(
        auditSession: AuditSession,
        selectedIDs: [String],
        allowIrreversibleSimulatorDeletion: Bool
    ) async throws -> ApplyOutcome {
        let resultURL = auditSession.directoryURL.appendingPathComponent("cleanup-result-\(UUID().uuidString).json")
        let engineURL = try engineURL
        var arguments = [
            engineURL.path,
            "apply",
            "--audit-file", auditSession.auditURL.path,
            "--ids"
        ]
        arguments.append(contentsOf: selectedIDs)
        arguments.append(contentsOf: [
            "--confirm", "I_APPROVED_THE_SELECTED_ITEMS",
            "--skip-busy",
            "--output", resultURL.path
        ])
        if allowIrreversibleSimulatorDeletion {
            arguments.append(contentsOf: [
                "--confirm-irreversible",
                "I_APPROVED_IRREVERSIBLE_SIMULATOR_DELETION"
            ])
        }

        do {
            _ = try await runProcess(
                executableURL: try pythonURL(),
                arguments: arguments,
                protectsTermination: true
            )
        } catch {
            // A non-zero exit can still contain a partial result for this run.
            guard FileManager.default.fileExists(atPath: resultURL.path) else { throw error }
        }
        let data = try Data(contentsOf: resultURL)
        let result = try JSONDecoder().decode(ApplyResult.self, from: data)
        let cleanupSessionID = UUID().uuidString
        let stagedAt = Date()
        var untrackedPaths: [String] = []
        let stagedItems = result.results.compactMap { applied -> StagedTrashItem? in
            guard applied.result == "moved-to-trash" else { return nil }
            guard let path = applied.path,
                  Self.isSafeTrashPath(path),
                  let candidate = auditSession.payload.candidates.first(where: { $0.id == applied.id }),
                  let original = candidate.fingerprint,
                  let identity = try? fileIdentity(atPath: path),
                  identity.device == original.device,
                  identity.inode == original.inode,
                  identity.modifiedNanoseconds == original.modifiedNanoseconds,
                  identity.owner == (original.owner ?? getuid()) else {
                untrackedPaths.append(applied.path ?? applied.id)
                return nil
            }
            return StagedTrashItem(
                candidateID: candidate.id,
                label: candidate.label,
                path: path,
                logicalBytes: candidate.bytes,
                device: identity.device,
                inode: identity.inode,
                owner: identity.owner,
                modifiedNanoseconds: identity.modifiedNanoseconds,
                stagedAt: stagedAt,
                originalPath: candidate.path,
                cleanupSessionID: cleanupSessionID
            )
        }
        let warning = untrackedPaths.isEmpty ? nil
            : "Moved to Trash but could not safely track these paths:\n\(untrackedPaths.joined(separator: "\n"))"
        return ApplyOutcome(result: result, stagedItems: stagedItems, trackingWarning: warning)
    }

    /// Restores one recorded item without replacing or merging any destination.
    public func restore(_ item: StagedTrashItem) async throws -> TrashRestoreResult {
        try await restore(
            item,
            trashRoot: Self.userTrashURL,
            allowedRoot: FileManager.default.homeDirectoryForCurrentUser,
            validateUsage: { try await validateRestoreUsage([item]) }
        )
    }

    /// Injected roots and usage checks keep tests isolated from the user's data.
    func restore(
        _ item: StagedTrashItem,
        trashRoot: URL,
        allowedRoot: URL,
        validateUsage: @escaping @Sendable () async throws -> Void
    ) async throws -> TrashRestoreResult {
        guard let originalPath = item.originalPath, !originalPath.isEmpty,
              item.owner != nil, item.modifiedNanoseconds != nil else {
            throw TrashRestoreError.unknownOriginalLocation
        }
        CleanupProcessRegistry.shared.beginMutation()
        defer { CleanupProcessRegistry.shared.endMutation() }
        try await validateUsage()
        return try await Task.detached(priority: .userInitiated) {
            try PreparedRestore(item, originalPath: originalPath, trashRoot: trashRoot, allowedRoot: allowedRoot,
                                directories: RestoreDirectoryPool()).restoreWithoutReplacing()
        }.value
    }

    /// A non-mutating preview. Confirmation must preflight the full set again.
    public func preflightRestore(_ items: [StagedTrashItem]) async throws {
        try await preflightRestore(items, trashRoot: Self.userTrashURL, allowedRoot: FileManager.default.homeDirectoryForCurrentUser,
                                   validateUsage: { try await validateRestoreUsage(items) })
    }

    func preflightRestore(_ items: [StagedTrashItem], trashRoot: URL, allowedRoot: URL,
                          validateUsage: @Sendable () async throws -> Void) async throws {
        guard let plan = BatchRestorePlan(items: items) else { throw TrashRestoreError.invalidBatch }
        try await validateUsage()
        try Task.checkCancellation()
        try await Task.detached(priority: .userInitiated) {
            _ = try PreparedRestore.prepareAll(plan, trashRoot: trashRoot, allowedRoot: allowedRoot)
        }.value
    }

    public func restoreBatch(_ items: [StagedTrashItem]) async throws -> BatchRestoreResult {
        try await restoreBatch(items, trashRoot: Self.userTrashURL, allowedRoot: FileManager.default.homeDirectoryForCurrentUser,
                               validateUsage: { try await validateRestoreUsage(items) })
    }

    func restoreBatch(_ items: [StagedTrashItem], trashRoot: URL, allowedRoot: URL,
                      validateUsage: @Sendable () async throws -> Void,
                      beforeMove: @escaping @Sendable (Int) throws -> Void = { _ in }) async throws -> BatchRestoreResult {
        guard let plan = BatchRestorePlan(items: items) else { throw TrashRestoreError.invalidBatch }
        CleanupProcessRegistry.shared.beginMutation()
        defer { CleanupProcessRegistry.shared.endMutation() }
        try await validateUsage()
        try Task.checkCancellation()
        return try await Task.detached(priority: .userInitiated) {
            let checked = try PreparedRestore.prepareAll(plan, trashRoot: trashRoot, allowedRoot: allowedRoot)
            var restored: [TrashRestoreResult] = []
            for (index, operation) in checked.enumerated() {
                do {
                    try beforeMove(index)
                    restored.append(try operation.restoreWithoutReplacing())
                } catch {
                    return BatchRestoreResult(restored: restored, failure: error.localizedDescription)
                }
            }
            return BatchRestoreResult(restored: restored, failure: nil)
        }.value
    }

    private func validateRestoreUsage(_ items: [StagedTrashItem]) async throws {
        let processOutput: String
        let openFilesOutput: String
        do {
            openFilesOutput = try await runProcess(
                executableURL: URL(fileURLWithPath: "/usr/sbin/lsof"),
                arguments: ["-n", "-P", "-Fn"],
                acceptedExitStatuses: [0, 1],
                inspectionTimeout: 15
            )
            processOutput = try await runProcess(
                executableURL: URL(fileURLWithPath: "/bin/ps"),
                arguments: ["-axo", "comm="],
                inspectionTimeout: 15
            )
        } catch {
            throw TrashRestoreError.usageCheckUnavailable
        }
        let openFileLines = openFilesOutput.split(separator: "\n")
        guard !processOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !openFilesOutput.contains("WARNING:"),
              !openFileLines.contains(where: { $0.hasPrefix("lsof:") }),
              openFileLines.contains(where: { $0.hasPrefix("p") && Int($0.dropFirst()) != nil }) else {
            throw TrashRestoreError.usageCheckUnavailable
        }
        try Self.validateRestoreUsage(items, processOutput: processOutput, openFilesOutput: openFilesOutput)
    }

    static func validateRestoreUsage(
        _ item: StagedTrashItem,
        processOutput: String,
        openFilesOutput: String
    ) throws {
        try validateRestoreUsage([item], processOutput: processOutput, openFilesOutput: openFilesOutput)
    }

    private static func validateRestoreUsage(_ items: [StagedTrashItem], processOutput: String, openFilesOutput: String) throws {
        let protectedTools: Set<String> = [
            "Xcode", "Simulator", "xcodebuild", "swift", "swiftc", "swift-frontend",
            "clang", "clang++", "ld", "xctest", "actool", "ibtool", "PackagePlugin"
        ]
        let processes = processOutput.split(separator: "\n").map {
            URL(fileURLWithPath: String($0).trimmingCharacters(in: .whitespaces)).lastPathComponent
        }
        guard !processes.contains(where: protectedTools.contains) else {
            throw TrashRestoreError.developmentToolsRunning
        }
        let paths = items.flatMap { [$0.path, $0.originalPath].compactMap { $0 } }
        let protectedPaths = Dictionary(paths.compactMap { path in AuditPathClaim(path).map { ($0.key, path) } },
                                       uniquingKeysWith: { first, _ in first })
        for line in openFilesOutput.split(separator: "\n") where line.hasPrefix("n/") {
            let openedPath = String(line.dropFirst())
            guard let claim = AuditPathClaim(openedPath) else { continue }
            if let inUse = protectedPaths[claim.key] ?? claim.parents.lazy.compactMap({ protectedPaths[$0] }).first {
                throw TrashRestoreError.itemInUse(inUse)
            }
        }
    }

    public func permanentlyDelete(_ items: [StagedTrashItem]) async throws -> PermanentDeleteResult {
        try await permanentlyDelete(items, trashRoot: Self.userTrashURL) { path in
            try FileManager.default.removeItem(atPath: path)
        }
    }

    func permanentlyDelete(
        _ items: [StagedTrashItem],
        trashRoot: URL,
        remove: @escaping @Sendable (String) throws -> Void
    ) async throws -> PermanentDeleteResult {
        CleanupProcessRegistry.shared.beginMutation()
        defer { CleanupProcessRegistry.shared.endMutation() }
        return try await Task.detached(priority: .userInitiated) {
            let before = VolumeCapacity.read(at: trashRoot).free
            var deletedPaths: [String] = []
            var missingPaths: [String] = []
            var logicalBytes: UInt64? = 0
            var existingItems: [StagedTrashItem] = []
            var failure: String?

            let root = trashRoot.standardizedFileURL
            guard root.path == root.resolvingSymlinksInPath().path else {
                throw CleanupServiceError.unsafeTrashPath(root.path)
            }
            let rootIdentity = try fileIdentity(atPath: root.path)

            for item in items {
                guard Self.isSafeTrashPath(item.path, root: root) else {
                    throw CleanupServiceError.unsafeTrashPath(item.path)
                }
                guard let identity = try fileIdentityIfPresent(atPath: item.path) else {
                    missingPaths.append(item.path)
                    continue
                }
                guard identity.matches(item) else {
                    throw CleanupServiceError.identityChanged(item.path)
                }
                existingItems.append(item)
            }

            // Validate the complete staged set before deleting the first item.
            // Recheck each identity again immediately before its own removal.
            for item in existingItems {
                do {
                    let currentRoot = try fileIdentity(atPath: root.path)
                    guard currentRoot.device == rootIdentity.device, currentRoot.inode == rootIdentity.inode,
                          try fileIdentity(atPath: item.path).matches(item) else {
                        throw CleanupServiceError.identityChanged(item.path)
                    }
                    try remove(item.path)
                    deletedPaths.append(item.path)
                    if let total = logicalBytes {
                        let sum = total.addingReportingOverflow(item.logicalBytes)
                        logicalBytes = sum.overflow ? nil : sum.partialValue
                    }
                } catch {
                    failure = "\(item.path): \(error.localizedDescription)"
                    break
                }
            }

            return PermanentDeleteResult(
                deletedPaths: deletedPaths,
                missingPaths: missingPaths,
                logicalBytes: logicalBytes,
                freeBytesBefore: before,
                freeBytesAfter: VolumeCapacity.read(at: trashRoot).free,
                failure: failure
            )
        }.value
    }

    public static func isSafeTrashPath(_ path: String) -> Bool {
        isSafeTrashPath(path, root: userTrashURL)
    }

    /// Checks only this receipt's direct child in the current user's Trash. Does not enumerate
    /// Trash, resolve symlinks, or modify anything. A later action must run its own validation.
    public static func stagedPresence(of item: StagedTrashItem) -> StagedItemPresence {
        stagedPresence(of: item, trashRoot: userTrashURL)
    }

    static func stagedPresence(
        of item: StagedTrashItem, trashRoot: URL, beforeRootRecheck: () throws -> Void = {}
    ) -> StagedItemPresence {
        let root = trashRoot.path
        let prefix = (root + "/").utf8
        guard item.owner == getuid(), let modified = item.modifiedNanoseconds,
              item.inode != 0, item.path.utf8.starts(with: prefix) else { return .unverified }
        // POSIX separators are bytes, including when a combining mark follows a slash.
        // The directory walker's String components must each be a single POSIX name as well.
        guard !root.split(separator: "/").contains(where: { $0.utf8.contains(0x2F) }) else { return .unverified }
        let leaf = item.path.utf8.dropFirst(prefix.count)
        guard !leaf.isEmpty, !leaf.contains(0), !leaf.contains(0x2F) else { return .unverified }
        let name = String(decoding: leaf, as: UTF8.self)
        guard name != ".", name != "..",
              let directory = try? RestoreDirectory(path: root, error: .unsafeTrash(root)),
              directory.identity.st_uid == getuid() else { return .unverified }

        var info = stat()
        let presence: StagedItemPresence
        if fstatat(directory.descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 {
            let kind = info.st_mode & S_IFMT
            guard kind == S_IFREG || kind == S_IFDIR,
                  item.device == info.st_dev, item.inode == info.st_ino, item.owner == info.st_uid,
                  modified / 1_000_000_000 == info.st_mtimespec.tv_sec,
                  modified % 1_000_000_000 == info.st_mtimespec.tv_nsec else { return .unverified }
            presence = .present
        } else {
            guard errno == ENOENT else { return .unverified }
            presence = .missing
        }
        do {
            try beforeRootRecheck()
            try directory.validateStillReachable()
            return presence
        } catch {
            return .unverified
        }
    }

    private static var userTrashURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
    }

    private static func isSafeTrashPath(_ path: String, root: URL) -> Bool {
        let candidate = URL(fileURLWithPath: path).standardizedFileURL
        return candidate.path == path && candidate.path != root.path
            && candidate.deletingLastPathComponent().path == root.standardizedFileURL.path
    }

    private var engineURL: URL {
        get throws {
            guard let url = Bundle.module.url(
                forResource: "xcode_disk_cleanup",
                withExtension: "py"
            ) else {
                throw CleanupServiceError.missingBundledEngine
            }
            return url
        }
    }

    private func pythonURL() throws -> URL {
        let candidates = [
            "/usr/bin/python3",
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3"
        ]
        guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw CleanupServiceError.missingPython
        }
        return URL(fileURLWithPath: path)
    }

    private func makeAuditDirectory() throws -> URL {
        let root = try applicationSupportDirectory()
            .appendingPathComponent("Audits", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let name = "\(stamp)-\(UUID().uuidString.prefix(8))"
        let directory = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    private func applicationSupportDirectory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = base.appendingPathComponent("Xcode Cleanup", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Runs a read-only system inspection using the same bounded process lifetime as restore.
    func inspectionOutput(_ executable: String, _ arguments: [String], timeout: TimeInterval,
                          acceptedExitStatuses: Set<Int32> = [0]) async throws -> String {
        try await runProcess(executableURL: URL(fileURLWithPath: executable), arguments: arguments,
                             acceptedExitStatuses: acceptedExitStatuses, inspectionTimeout: timeout)
    }

    private func runProcess(
        executableURL: URL,
        arguments: [String],
        protectsTermination: Bool = false,
        acceptedExitStatuses: Set<Int32> = [0],
        inspectionTimeout: TimeInterval? = nil
    ) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            let messages = Pipe()
            process.executableURL = executableURL
            process.arguments = arguments
            process.standardOutput = messages
            process.standardError = messages
            process.environment = ProcessInfo.processInfo.environment.merging(
                ["PYTHONUNBUFFERED": "1"],
                uniquingKeysWith: { _, new in new }
            )

            try process.run()
            if let inspectionTimeout {
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + inspectionTimeout) {
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                }
            }
            CleanupProcessRegistry.shared.insert(
                process,
                protectsTermination: protectsTermination
            )
            defer { CleanupProcessRegistry.shared.remove(process) }
            let output = String(decoding: messages.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            guard acceptedExitStatuses.contains(process.terminationStatus) else {
                let message = output.trimmingCharacters(in: .whitespacesAndNewlines)
                throw CleanupServiceError.commandFailed(
                    message.isEmpty ? "Cleanup engine failed with status \(process.terminationStatus)." : message
                )
            }
            return output
        }.value
    }
}

private final class CleanupProcessRegistry: @unchecked Sendable {
    static let shared = CleanupProcessRegistry()

    private let lock = NSLock()
    private var processes: [ObjectIdentifier: Process] = [:]
    private var protectedProcesses: Set<ObjectIdentifier> = []
    private var explicitMutationCount = 0

    var isMutationInProgress: Bool {
        lock.withLock {
            !protectedProcesses.isEmpty || explicitMutationCount > 0
        }
    }

    func insert(_ process: Process, protectsTermination: Bool) {
        lock.withLock {
            let identifier = ObjectIdentifier(process)
            processes[identifier] = process
            if protectsTermination {
                protectedProcesses.insert(identifier)
            }
        }
    }

    func remove(_ process: Process) {
        _ = lock.withLock {
            let identifier = ObjectIdentifier(process)
            protectedProcesses.remove(identifier)
            return processes.removeValue(forKey: identifier)
        }
    }

    func beginMutation() {
        lock.withLock {
            explicitMutationCount += 1
        }
    }

    func endMutation() {
        lock.withLock {
            explicitMutationCount = max(0, explicitMutationCount - 1)
        }
    }

    func terminateAll() {
        let runningProcesses = lock.withLock {
            Array(processes.values)
        }
        for process in runningProcesses where process.isRunning {
            process.terminate()
        }
    }
}

private struct FileIdentity {
    let device: UInt64
    let inode: UInt64
    let owner: UInt32
    let modifiedNanoseconds: UInt64

    func matches(_ item: StagedTrashItem) -> Bool {
        device == item.device && inode == item.inode && owner == (item.owner ?? getuid())
            && (item.modifiedNanoseconds.map { $0 == modifiedNanoseconds } ?? true)
    }
}

private func fileIdentity(atPath path: String) throws -> FileIdentity {
    guard let identity = try fileIdentityIfPresent(atPath: path) else {
        throw CleanupServiceError.identityChanged(path)
    }
    return identity
}

private func fileIdentityIfPresent(atPath path: String) throws -> FileIdentity? {
    var info = stat()
    guard lstat(path, &info) == 0 else {
        if errno == ENOENT { return nil }
        throw CleanupServiceError.identityChanged(path)
    }
    guard (info.st_mode & S_IFMT) != S_IFLNK else {
        throw CleanupServiceError.identityChanged(path)
    }
    return FileIdentity(
        device: UInt64(info.st_dev),
        inode: UInt64(info.st_ino),
        owner: info.st_uid,
        modifiedNanoseconds: UInt64(max(0, info.st_mtimespec.tv_sec)) * 1_000_000_000
            + UInt64(info.st_mtimespec.tv_nsec)
    )
}

/// Synchronous and local to one operation. Pin one descriptor per exact directory, not three per item.
private final class RestoreDirectoryPool {
    private var opened: [Data: RestoreDirectory] = [:]
    func directory(_ path: String, error: TrashRestoreError) throws -> RestoreDirectory {
        let key = Data(path.utf8)
        if let existing = opened[key] { return existing }
        let result = try RestoreDirectory(path: path, error: error)
        opened[key] = result
        return result
    }
}

private struct PreparedRestore {
    let item: StagedTrashItem
    let originalPath: String
    let sourceName: String
    let destinationName: String
    let home: RestoreDirectory
    let trash: RestoreDirectory
    let destination: RestoreDirectory

    static func prepareAll(_ plan: BatchRestorePlan, trashRoot: URL, allowedRoot: URL) throws -> [Self] {
        let directories = RestoreDirectoryPool()
        return try plan.items.map { item in
            guard let path = item.originalPath else { throw TrashRestoreError.unknownOriginalLocation }
            return try Self(item, originalPath: path, trashRoot: trashRoot, allowedRoot: allowedRoot, directories: directories)
        }
    }

    init(_ item: StagedTrashItem, originalPath: String, trashRoot: URL, allowedRoot: URL, directories: RestoreDirectoryPool) throws {
        self.item = item
        self.originalPath = originalPath
        let root = allowedRoot.path, trashPath = trashRoot.path
        let sourcePrefix = (trashPath + "/").utf8
        guard isCanonicalAbsolutePath(originalPath), originalPath.utf8.starts(with: (root + "/").utf8),
              !originalPath.utf8.elementsEqual(trashPath.utf8), !originalPath.utf8.starts(with: sourcePrefix),
              let separator = originalPath.utf8.lastIndex(of: 0x2f) else { throw TrashRestoreError.unsafeDestination(originalPath) }
        let parent = String(decoding: originalPath.utf8[..<separator], as: UTF8.self)
        destinationName = String(decoding: originalPath.utf8.suffix(from: originalPath.utf8.index(after: separator)), as: UTF8.self)
        let leaf = item.path.utf8.dropFirst(sourcePrefix.count)
        guard item.path.utf8.starts(with: sourcePrefix), !leaf.isEmpty, !leaf.contains(0x2f),
              isCanonicalAbsolutePath(item.path), trashPath.utf8.starts(with: (root + "/").utf8) else {
            throw TrashRestoreError.unsafeTrash(item.path)
        }
        sourceName = String(decoding: leaf, as: UTF8.self)

        home = try directories.directory(root, error: .unsafeDestination(root))
        trash = try directories.directory(trashPath, error: .unsafeTrash(trashPath))
        destination = try directories.directory(parent, error: .unsafeDestination(parent))
        guard home.identity.st_uid == getuid(), trash.identity.st_uid == getuid(), item.owner == getuid(),
              destination.hasAncestor(matching: home.identity), trash.hasAncestor(matching: home.identity),
              !destination.hasAncestor(matching: trash.identity) else { throw TrashRestoreError.unsafeDestination(originalPath) }
        guard trash.identity.st_dev == destination.identity.st_dev else { throw TrashRestoreError.moveFailed(originalPath, EXDEV) }
        try validate()
    }

    private func validate() throws {
        try home.validateStillReachable()
        try trash.validateStillReachable()
        try destination.validateStillReachable()
        try requireAbsentDestination(directory: destination, name: destinationName, path: originalPath)
        guard faccessat(trash.descriptor, ".", W_OK | X_OK, 0) == 0,
              faccessat(destination.descriptor, ".", W_OK | X_OK, 0) == 0 else {
            throw TrashRestoreError.moveFailed(originalPath, errno)
        }
        try validateRestoreSource(item, directory: trash, name: sourceName)
    }

    func restoreWithoutReplacing() throws -> TrashRestoreResult {
        try validate()
        // No fall back to copying or replacing. Even a destination created after preflight cannot be clobbered.
        guard renameatx_np(trash.descriptor, sourceName, destination.descriptor, destinationName, UInt32(RENAME_EXCL)) == 0 else {
            let code = errno
            if code == EEXIST || code == ENOTEMPTY { throw TrashRestoreError.destinationExists(originalPath) }
            throw TrashRestoreError.moveFailed(originalPath, code)
        }
        return TrashRestoreResult(trashPath: item.path, restoredPath: originalPath)
    }
}

/// Opens every ancestor independently with O_NOFOLLOW; checking only the leaf
/// would allow an intermediate symlink to redirect an otherwise valid path.
private final class RestoreDirectory {
    let descriptor: Int32
    let identity: stat
    private let ancestorIdentities: [stat]
    private let path: String
    private let error: TrashRestoreError

    init(path: String, error: TrashRestoreError) throws {
        guard isCanonicalAbsolutePath(path) else { throw error }
        var current = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard current >= 0 else { throw error }
        var ancestors: [stat] = []
        for component in path.utf8.split(separator: 0x2f) {
            let next = openat(current, String(decoding: component, as: UTF8.self), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(current)
            guard next >= 0 else { throw error }
            current = next
            var ancestor = stat()
            guard fstat(current, &ancestor) == 0 else {
                close(current)
                throw error
            }
            ancestors.append(ancestor)
        }
        var info = stat()
        guard fstat(current, &info) == 0 else {
            close(current)
            throw error
        }
        descriptor = current
        identity = info
        ancestorIdentities = ancestors
        self.path = path
        self.error = error
    }

    deinit { close(descriptor) }

    func hasAncestor(matching other: stat) -> Bool {
        ancestorIdentities.contains { $0.st_dev == other.st_dev && $0.st_ino == other.st_ino }
    }

    func validateStillReachable() throws {
        let current = try RestoreDirectory(path: path, error: error)
        guard current.identity.st_dev == identity.st_dev,
              current.identity.st_ino == identity.st_ino,
              current.identity.st_uid == identity.st_uid else { throw error }
    }
}

/// Validate lexical components without Foundation's standardization, which can
/// shorten a real /private/var path to the symlink alias /var on macOS.
private func isCanonicalAbsolutePath(_ path: String) -> Bool {
    path == "/" || AuditPathClaim(path)?.isCanonical == true
}

private func validateRestoreSource(_ item: StagedTrashItem, directory: RestoreDirectory, name: String) throws {
    var info = stat()
    guard fstatat(directory.descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
          (info.st_mode & S_IFMT) == S_IFREG || (info.st_mode & S_IFMT) == S_IFDIR,
          let modified = item.modifiedNanoseconds, item.device == info.st_dev, item.inode == info.st_ino,
          item.owner == info.st_uid, modified / 1_000_000_000 == info.st_mtimespec.tv_sec,
          modified % 1_000_000_000 == info.st_mtimespec.tv_nsec else {
        throw TrashRestoreError.identityChanged(item.path)
    }
    guard info.st_dev == directory.identity.st_dev else { throw TrashRestoreError.moveFailed(item.path, EXDEV) }
}

private func requireAbsentDestination(directory: RestoreDirectory, name: String, path: String) throws {
    var info = stat()
    if fstatat(directory.descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 {
        throw TrashRestoreError.destinationExists(path)
    }
    guard errno == ENOENT else { throw TrashRestoreError.unsafeDestination(path) }
}
