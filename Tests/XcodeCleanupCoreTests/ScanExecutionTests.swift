//
//  ScanExecutionTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//
import Foundation
import Testing
@testable import XcodeCleanupCore

struct ScanExecutionTests {
    @Test func shutdownCancelsPreparingWorkersAndRejectsLateRegistration() throws {
        let registry = ScanProcessRegistry()
        let preparing = ScanProcessLifetime()
        let registered = registry.insert(preparing)
        #expect(registered != nil)
        registry.cancelAll()
        #expect(throws: CancellationError.self) {
            _ = try preparing.execute(executable: URL(fileURLWithPath: "/bin/sh"),
                                      arguments: ["-c", "exit 0"], progress: { _ in })
        }
        let late = registry.insert(ScanProcessLifetime())
        #expect(late == nil)
        if let registered { registry.remove(registered) }
        registry.cancelAll()
        let afterRemoval = registry.insert(ScanProcessLifetime())
        #expect(afterRemoval == nil)
    }

    @Test func cancellationAndStaleCompletionNeverAuthorizeResults() throws {
        var lifecycle = ScanLifecycle()
        let firstValue = lifecycle.begin()
        let first = try #require(firstValue)
        let duplicate = lifecycle.begin()
        #expect(duplicate == nil)
        lifecycle.cancel()
        #expect(!lifecycle.accepts(first))
        let cancelledSuccess = lifecycle.finish(first, succeeded: true)
        #expect(!cancelledSuccess)
        #expect(!lifecycle.hasCurrentResults)
        let secondValue = lifecycle.begin()
        let second = try #require(secondValue)
        let staleSuccess = lifecycle.finish(first, succeeded: true)
        #expect(!staleSuccess)
        #expect(lifecycle.id == second)
        let currentSuccess = lifecycle.finish(second, succeeded: true)
        #expect(currentSuccess)
        #expect(lifecycle.hasCurrentResults)
        lifecycle.invalidate()
        #expect(!lifecycle.hasCurrentResults)
    }

    @Test func failedRecheckCannotAuthorizePreviousResults() throws {
        var lifecycle = ScanLifecycle()
        let firstValue = lifecycle.begin()
        let first = try #require(firstValue)
        lifecycle.finish(first, succeeded: true)
        let nextValue = lifecycle.begin()
        let next = try #require(nextValue)
        #expect(!lifecycle.hasCurrentResults)
        lifecycle.finish(next, succeeded: false)
        #expect(!lifecycle.hasCurrentResults)
    }

    @Test func acceptsOnlyKnownProtocolStages() {
        for stage in ScanStage.allCases { #expect(ScanStage.parse("MAC_CLEANUP_STAGE:" + stage.rawValue) == stage) }
        #expect(ScanStage.parse("MAC_CLEANUP_STAGE:delete") == nil)
        #expect(ScanStage.parse("error: MAC_CLEANUP_STAGE:bundles") == nil)
        #expect(ScanStage.parse("MAC_CLEANUP_STAGE:bundles\nextra") == nil)
    }

    @Test(.timeLimit(.minutes(1))) func streamsStagesAndPreservesFailure() async throws {
        let (stream, continuation) = AsyncStream<ScanStage>.makeStream()
        let output = try await ScanProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "printf 'MAC_CLEANUP_STAGE:bundles\\nfinished\\n'"]) { continuation.yield($0) }
        continuation.finish()
        var stages: [ScanStage] = []
        for await stage in stream { stages.append(stage) }
        #expect(stages == [.bundles])
        #expect(output.contains("finished"))
        await #expect(throws: CleanupServiceError.self) {
            _ = try await ScanProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "printf 'fixture failure'; exit 7"], progress: { _ in })
        }
    }

    @Test(.timeLimit(.minutes(1))) func cancelsOwnedGroupWithoutStoppingIndependentScan() async throws {
        let (stream, continuation) = AsyncStream<ScanStage>.makeStream()
        let task = Task {
            try await ScanProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "trap '' TERM; sleep 30 & printf 'MAC_CLEANUP_STAGE:activity\\n'; wait"]) {
                continuation.yield($0)
            }
        }
        var iterator = stream.makeAsyncIterator()
        let startedStage = await iterator.next()
        #expect(startedStage == .activity)
        let survivor = Task {
            try await ScanProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "sleep 0.1; printf 'independent'"] , progress: { _ in })
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(try await survivor.value == "independent")
        continuation.finish()
    }

    @Test(.timeLimit(.minutes(1))) func cancellationBeforeLaunchAndMissingExecutableReturn() async {
        let task = Task {
            try Task.checkCancellation()
            return try await ScanProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "sleep 30"], progress: { _ in })
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        await #expect(throws: POSIXError.self) {
            _ = try await ScanProcessRunner.run(executable: URL(fileURLWithPath: "/does-not-exist-mac-cleanup-fixture"),
                arguments: [], progress: { _ in })
        }
    }

    @Test(.timeLimit(.minutes(1))) func cancellationKillsDetachedOutputChildAfterLeaderExits() async throws {
        let directory = URL(fileURLWithPath: "/private/tmp").appendingPathComponent("mac-cleanup-cancel-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("child-pid")
        let (stream, continuation) = AsyncStream<ScanStage>.makeStream()
        let script = #"sh -c 'trap "" TERM; echo $$ > "$1"; exec sleep 30' fixture "$1" </dev/null >/dev/null 2>&1 & while [ ! -s "$1" ]; do sleep 0.01; done; printf 'MAC_CLEANUP_STAGE:activity\n'; wait"#
        let task = Task {
            try await ScanProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", script, "fixture", marker.path]) { continuation.yield($0) }
        }
        var iterator = stream.makeAsyncIterator()
        let startedStage = await iterator.next()
        #expect(startedStage == .activity)
        let child = try String(contentsOf: marker).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(Int32(child) != nil)
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        let state = try await ScanProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", #"/bin/ps -p "$1" -o state= || true"#, "fixture", child], progress: { _ in })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(state.isEmpty || state.hasPrefix("Z"))
        continuation.finish()
    }
}
