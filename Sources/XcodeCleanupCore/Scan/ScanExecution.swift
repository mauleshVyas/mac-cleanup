//
//  ScanExecution.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import Darwin
import Foundation

public enum ScanStage: String, Codable, CaseIterable, Sendable {
    case preparing, activity, caches, storage, xcode, simulators, bundles, codex, measurements, finishing

    public static func parse(_ line: String) -> Self? {
        let prefix = "MAC_CLEANUP_STAGE:"
        guard line.hasPrefix(prefix) else { return nil }
        return Self(rawValue: String(line.dropFirst(prefix.count)))
    }
}

/// Only a complete, non-cancelled run can replace the prior audit's authority.
public struct ScanLifecycle: Equatable, Sendable {
    public private(set) var id: UUID?
    public private(set) var isCancelling = false
    public private(set) var hasCurrentResults = false
    public init() {}
    public mutating func begin() -> UUID? {
        guard id == nil else { return nil }
        let value = UUID()
        id = value
        isCancelling = false
        hasCurrentResults = false
        return value
    }
    public mutating func cancel() { if id != nil { isCancelling = true } }
    public func accepts(_ run: UUID) -> Bool { id == run && !isCancelling }
    @discardableResult public mutating func finish(_ run: UUID, succeeded: Bool) -> Bool {
        guard id == run else { return false }
        hasCurrentResults = succeeded && !isCancelling
        id = nil
        isCancelling = false
        return hasCurrentResults
    }
    public mutating func invalidate() { hasCurrentResults = false }
}

/// A read-only scanner owns one POSIX process group. Apply/restore/delete never
/// use this runner. Blocking pipe I/O stays on a GCD worker, not a Swift executor.
enum ScanProcessRunner {
    private static let registry = ScanProcessRegistry()
    static func cancelAll() { registry.cancelAll() }
    static func run(executable: URL, arguments: [String],
                    progress: @escaping @Sendable (ScanStage) -> Void) async throws -> String {
        let lifetime = ScanProcessLifetime()
        guard let id = registry.insert(lifetime) else { throw CancellationError() }
        defer { registry.remove(id) }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        try lifetime.execute(executable: executable, arguments: arguments, progress: progress)
                    })
                }
            }
        } onCancel: {
            lifetime.cancel()
        }
    }
}

/// Only read-only scan lifetimes are registered here, under a lock.
final class ScanProcessRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var active: [UUID: ScanProcessLifetime] = [:]
    private var isShuttingDown = false
    func insert(_ value: ScanProcessLifetime) -> UUID? {
        lock.withLock {
            guard !isShuttingDown else { return nil }
            let id = UUID()
            active[id] = value
            return id
        }
    }
    func remove(_ id: UUID) { _ = lock.withLock { active.removeValue(forKey: id) } }
    /// Permanent application shutdown: no later worker may register or spawn.
    func cancelAll() {
        let lifetimes = lock.withLock {
            isShuttingDown = true
            return Array(active.values)
        }
        lifetimes.forEach { $0.cancel(immediately: true) }
    }
}

/// Safety invariant: all PID/cancel/reap transitions are serialized by `lock`.
/// The child is born in its own group (not reassigned after launch). A PID stays
/// unreaped until group cancellation/pipe drain completes, preventing PID reuse.
final class ScanProcessLifetime: @unchecked Sendable {
    private let lock = NSLock()
    private var pid: pid_t?
    private var cancelled = false
    private var cancellationDeadline: DispatchTime?

    func cancel(immediately: Bool = false) {
        let shouldEscalate = lock.withLock {
            if cancelled && !immediately { return false }
            cancelled = true
            guard let pid else { return false }
            cancellationDeadline = immediately ? .now() : .now() + 0.5
            kill(-pid, immediately ? SIGKILL : SIGTERM)
            return !immediately
        }
        if shouldEscalate {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) { [self] in
                lock.withLock { if let pid { kill(-pid, SIGKILL) } }
            }
        }
    }

    func execute(executable: URL, arguments: [String],
                 progress: @escaping @Sendable (ScanStage) -> Void) throws -> String {
        var descriptors: [Int32] = [0, 0]
        guard pipe(&descriptors) == 0 else { throw POSIXError(.EMFILE) }
        let reader = FileHandle(fileDescriptor: descriptors[0], closeOnDealloc: true)
        var writerOpen = true
        defer { if writerOpen { close(descriptors[1]) }; try? reader.close() }
        guard fcntl(descriptors[0], F_SETFD, FD_CLOEXEC) == 0,
              fcntl(descriptors[1], F_SETFD, FD_CLOEXEC) == 0 else { throw POSIXError(.EIO) }
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw POSIXError(.ENOMEM) }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { throw POSIXError(.ENOMEM) }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawn_file_actions_adddup2(&actions, descriptors[1], STDOUT_FILENO) == 0,
              posix_spawn_file_actions_adddup2(&actions, descriptors[1], STDERR_FILENO) == 0,
              posix_spawn_file_actions_addclose(&actions, descriptors[0]) == 0,
              posix_spawn_file_actions_addclose(&actions, descriptors[1]) == 0,
              posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawnattr_setpgroup(&attributes, 0) == 0 else { throw POSIXError(.EINVAL) }
        let argv = ([executable.path] + arguments).map { strdup($0) } + [nil]
        let environment = ProcessInfo.processInfo.environment.merging(["PYTHONUNBUFFERED": "1"]) { _, new in new }
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        let child: pid_t = try lock.withLock {
            guard !cancelled else { throw CancellationError() }
            var launched: pid_t = 0
            // Both arrays always contain an executable/environment plus a null terminator.
            let code = argv.withUnsafeBufferPointer { arguments in
                envp.withUnsafeBufferPointer { environment in
                    posix_spawn(&launched, executable.path, &actions, &attributes,
                                UnsafeMutablePointer(mutating: arguments.baseAddress!),
                                UnsafeMutablePointer(mutating: environment.baseAddress!))
                }
            }
            guard code == 0 else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
            pid = launched
            return launched
        }
        close(descriptors[1]); writerOpen = false
        var output = Data()
        var pending = Data()
        // Scanner stages are a tiny machine protocol, never arbitrary tool output.
        while true {
            let chunk = reader.availableData
            if chunk.isEmpty { break }
            output.append(chunk)
            if output.count > 65_536 { output.removeFirst(output.count - 65_536) }
            pending.append(chunk)
            while let newline = pending.firstIndex(of: 10) {
                let line = String(decoding: pending[..<newline], as: UTF8.self)
                pending.removeSubrange(...newline)
                if let stage = ScanStage.parse(line), !lock.withLock({ cancelled }) { progress(stage) }
            }
            if pending.count > 4_096 { pending.removeAll() }
        }
        var status: Int32 = 0
        while true {
            let result = lock.withLock {
                // A descendant may close its inherited output pipe and ignore
                // SIGTERM after the leader exits. Keep the leader unreaped until
                // escalation, so its group ID cannot be reused underneath us.
                if cancelled, let deadline = cancellationDeadline {
                    if DispatchTime.now() < deadline { return pid_t(0) }
                    kill(-child, SIGKILL)
                }
                let result = waitpid(child, &status, WNOHANG)
                if result == child || (result < 0 && errno != EINTR) { pid = nil }
                return result
            }
            if result == child { break }
            if result < 0 && errno != EINTR { throw POSIXError(.ECHILD) }
            Thread.sleep(forTimeInterval: 0.01)
        }
        if lock.withLock({ cancelled }) { throw CancellationError() }
        guard status == 0 else {
            throw CleanupServiceError.commandFailed(String(decoding: output, as: UTF8.self))
        }
        return String(decoding: output, as: UTF8.self)
    }
}
