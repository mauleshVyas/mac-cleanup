//
//  StorageInsightsTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import Foundation
import Testing
@testable import XcodeCleanupCore

struct StorageInsightsTests {
    private let now = Date(timeIntervalSince1970: 100_000)

    @Test func smallChangesNeverRoundToZeroMegabytes() {
        let zero = StorageFormat.preciseBytes(0)
        for value: UInt64 in [1, 512, 1_024, 4_096, 1_048_575] {
            #expect(StorageFormat.preciseBytes(value) != zero)
            #expect(StorageFormat.preciseBytes(value) != StorageFormat.bytes(0))
        }
        #expect(StorageFormat.preciseBytes(1_048_576) == StorageFormat.bytes(1_048_576))
    }

    private func measurement(_ path: String, _ bytes: UInt64, category: String = "Bundles") -> StorageMeasurement {
        StorageMeasurement(id: path, label: path, category: category, path: path, bytes: bytes)
    }

    private func snapshot(_ id: String, _ items: [StorageMeasurement], scope: String = "host|home") -> StorageSnapshot {
        StorageSnapshot(id: id, date: now, scope: scope, measurements: items)
    }

    @Test func firstScanDoesNotClaimAllExistingBytesAreGrowth() {
        let comparison = StorageComparison(current: snapshot("a", [measurement("/cache", 100)]), baseline: nil)
        #expect(comparison.newCount == 1)
        #expect(comparison.matchedCount == 0)
        #expect(comparison.locations.first?.previousBytes == nil)
        #expect(comparison.locations.first?.increased == false)
        #expect(comparison.categories.isEmpty)
    }

    @Test func missingAndNewLocationsNeverPretendToBeFreedOrGrown() {
        let old = snapshot("a", [measurement("/a", 100), measurement("/unreadable", 1_000)])
        let new = snapshot("b", [measurement("/a", 250), measurement("/new", 5_000)])
        let comparison = StorageComparison(current: new, baseline: old)
        #expect(comparison.matchedCount == 1)
        #expect(comparison.newCount == 1)
        #expect(comparison.unmeasuredCount == 1)
        #expect(comparison.categories.first?.magnitude == 150)
        #expect(comparison.categories.first?.measurement.bytes == 250)
    }

    @Test func parentChildAndDuplicateIDsCannotDoubleCount() {
        let value = snapshot("a", [measurement("/cache/a", 10), measurement("/cache", 20),
                                   measurement("/cache", 20), measurement("/cache-other", 30)])
        #expect(value.measurements.count == 2)
        #expect(value.measurements.reduce(0) { $0 + $1.bytes } == 50)
    }

    @Test func changedScopeOrCategoryRequiresANewBaseline() {
        let old = snapshot("a", [measurement("/a", 100)])
        let relocated = snapshot("b", [measurement("/a", 200)], scope: "different-host|home")
        #expect(StorageComparison(current: relocated, baseline: old).matchedCount == 0)
        let recategorized = snapshot("b", [measurement("/a", 200, category: "Different")])
        #expect(StorageComparison(current: recategorized, baseline: old).matchedCount == 0)
    }

    @Test func largeSignedDeltasAndCategoryTotalsDoNotOverflow() {
        let old = snapshot("a", [measurement("/a", .max), measurement("/b", 0)])
        let new = snapshot("b", [measurement("/a", 0), measurement("/b", .max)])
        let value = StorageComparison(current: new, baseline: old)
        #expect(value.locations.first?.increased == true)
        #expect(value.locations.first?.magnitude == .max)
        #expect(value.categories.first?.magnitude == 0)
    }

    @Test func projectsAggregateOnlyMatchedLocationsWithExplicitOwners() {
        func owned(_ path: String, _ bytes: UInt64) -> StorageMeasurement {
            StorageMeasurement(id: path, label: path, category: "Bundles", project: "Demo", path: path, bytes: bytes)
        }
        let before = snapshot("a", [owned("/build", 100), owned("/tests", 200), measurement("/misc", 99)])
        let after = snapshot("b", [owned("/build", 120), owned("/tests", 250), owned("/new", 500), measurement("/misc", 199)])
        let changes = StorageComparison(current: after, baseline: before)
        #expect(changes.projects.count == 1)
        #expect(changes.projects.first?.magnitude == 70)
        #expect(changes.projects.first?.measurement.bytes == 370)
    }

    @Test func historyKeepsOnlySixtyUniqueSnapshotsAndRoundTrips() throws {
        var history = StorageHistory()
        for index in 0..<70 {
            history.record(StorageSnapshot(id: String(index), date: now.addingTimeInterval(Double(index)),
                                           scope: "host|home", measurements: [measurement("/a", UInt64(index))]))
        }
        #expect(history.snapshots.count == 60)
        #expect(history.snapshots.first?.id == "10")
        history.record(StorageSnapshot(id: "69", date: now.addingTimeInterval(69), scope: "host|home", measurements: []))
        #expect(history.snapshots.count == 60)
        let directory = URL(fileURLWithPath: "/private/tmp/StorageHistoryTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("history.json")
        try history.save(to: file)
        #expect(try StorageHistory.load(from: file) == history)
    }

    @Test func legacyPreferencesKeepEnabledSettingsAndOverridesRoundTrip() throws {
        let legacy = Data(#"{"scheduledChecksEnabled":true,"checkIntervalHours":4,"notificationsEnabled":true,"keepLatestTestBundles":3,"excludedPaths":["/Users/fixture/keep"]}"#.utf8)
        var prefs = try JSONDecoder().decode(CleanupPreferences.self, from: legacy)
        #expect(prefs.scheduledChecksEnabled && prefs.notificationsEnabled)
        #expect(prefs.checkIntervalHours == 4)
        #expect(prefs.keepLatestTestBundles == 3)
        #expect(prefs.projectPolicies.isEmpty)
        prefs.projectPolicies["mobilebuildmcp:demo:branch"] = ProjectRetentionPolicy(keepLatest: 1, minimumAgeHours: 72)
        let roundTrip = try JSONDecoder().decode(CleanupPreferences.self, from: JSONEncoder().encode(prefs))
        #expect(roundTrip == prefs)
        #expect(roundTrip.policy(for: "mobilebuildmcp:other").keepLatest == 3)
        #expect(roundTrip.policy(for: "mobilebuildmcp:demo:branch").minimumAgeHours == 72)
        #expect(roundTrip.auditArguments.last?.contains(#""maximum_bytes":null"#) == true)
    }

    @Test func projectPolicySerializationIsStableAndInvalidatesDiscoveryOnlyOnChanges() {
        var first = CleanupPreferences()
        var second = CleanupPreferences()
        let a = ProjectRetentionPolicy(keepLatest: 3, maximumBytes: 10)
        first.projectPolicies = ["mobilebuildmcp:b": a, "mobilebuildmcp:a": a]
        second.projectPolicies = ["mobilebuildmcp:a": a, "mobilebuildmcp:b": a]
        #expect(first.hasSameDiscoveryPolicy(as: second))
        second.projectPolicies["mobilebuildmcp:a"]?.maximumBytes = 20
        #expect(!first.hasSameDiscoveryPolicy(as: second))
        #expect(!first.auditArguments.contains("apply"))
    }

    @Test func malformedHistoryIsNotReplacedByReading() throws {
        let directory = URL(fileURLWithPath: "/private/tmp/StorageHistoryTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("history.json")
        let bytes = Data("invalid".utf8)
        try bytes.write(to: file)
        #expect(throws: DecodingError.self) { try StorageHistory.load(from: file) }
        #expect(try Data(contentsOf: file) == bytes)
    }

    @Test func malformedProjectRulePreservesOtherSettingsAndBlocksAudit() async throws {
        let data = Data(#"{"scheduledChecksEnabled":true,"notificationsEnabled":true,"excludedPaths":["/Users/fixture/keep"],"projectPolicies":{"mobilebuildmcp:demo":{"keep_latest":2,"minimum_age_hours":24,"maximum_bytes":-1},"mobilebuildmcp:valid":{"keep_latest":3,"minimum_age_hours":24,"maximum_bytes":null}}}"#.utf8)
        let prefs = try JSONDecoder().decode(CleanupPreferences.self, from: data)
        #expect(prefs.notificationsEnabled && prefs.scheduledChecksEnabled)
        #expect(prefs.excludedPaths == ["/Users/fixture/keep"])
        #expect(prefs.invalidProjectPolicyIDs == ["mobilebuildmcp:demo"])
        #expect(prefs.projectPolicies["mobilebuildmcp:valid"]?.keepLatest == 3)
        let reloaded = try JSONDecoder().decode(CleanupPreferences.self, from: JSONEncoder().encode(prefs))
        #expect(reloaded == prefs)
        do {
            _ = try await CleanupService().audit(scanRoots: [], preferences: prefs)
            Issue.record("Invalid policies must prevent starting the scanner")
        } catch CleanupServiceError.invalidProjectPolicies {
            // The audit guard fires before creating output directories or launching tools.
        } catch {
            Issue.record("Unexpected refusal: \(error)")
        }
    }
}

struct ScanScheduleTests {
    private let now = Date(timeIntervalSince1970: 100_000)

    private func status(_ schedule: ScanSchedule, at date: Date, enabled: Bool = true,
                        active: Bool = false, selection: Bool = false, prompt: Bool = false, busy: Bool = false) -> ScanSchedule.Status {
        schedule.status(now: date, enabled: enabled, appIsActive: active, hasSelection: selection,
                        isPresentingPrompt: prompt, isWorking: busy)
    }

    @Test func overdueScheduleCatchesUpOnceAndRetriesInFiveMinutes() {
        var schedule = ScanSchedule(now: now, intervalHours: 4)
        let later = now.addingTimeInterval(8 * 3600)
        #expect(status(schedule, at: later) == .ready)
        schedule.started(at: later)
        #expect(status(schedule, at: later) == .waiting)
        schedule.deferred(at: later, reason: "busy")
        #expect(schedule.nextCheck == later.addingTimeInterval(300))
        #expect(status(schedule, at: later.addingTimeInterval(299)) == .waiting)
        #expect(status(schedule, at: later.addingTimeInterval(300)) == .ready)
        #expect(schedule.lastSuccess == nil)
    }

    @Test func successUsesFullIntervalAndClearsRetryReason() {
        var schedule = ScanSchedule(now: now, intervalHours: 4)
        schedule.started(at: now)
        schedule.deferred(at: now, reason: "failed")
        schedule.succeeded(at: now, intervalHours: 4)
        #expect(schedule.nextCheck == now.addingTimeInterval(14_400))
        #expect(schedule.lastSuccess == now)
        #expect(schedule.lastAttempt == now)
        #expect(schedule.failureReason == nil)
        #expect(status(schedule, at: now, busy: true) == .working)
    }

    @Test func interactionDeferralsDoNotConsumeTheSchedule() {
        let schedule = ScanSchedule(now: now.addingTimeInterval(-14_400), intervalHours: 4)
        #expect(status(schedule, at: now, active: true) == .appActive)
        #expect(status(schedule, at: now, selection: true) == .selection)
        #expect(status(schedule, at: now, prompt: true) == .review)
        #expect(status(schedule, at: now, busy: true) == .working)
        #expect(status(schedule, at: now, enabled: false) == .disabled)
        #expect(status(schedule, at: now) == .ready)
    }

    @Test func pausePersistsAcrossRestartAndResumeDoesNotLoseDueTime() throws {
        var schedule = ScanSchedule(now: now.addingTimeInterval(-14_400), intervalHours: 4)
        schedule.pause(at: now)
        var reloaded = try JSONDecoder().decode(ScanSchedule.self, from: JSONEncoder().encode(schedule))
        #expect(status(reloaded, at: now) == .paused)
        #expect(reloaded.nextEligibleCheck == now.addingTimeInterval(3_600))
        #expect(status(reloaded, at: now.addingTimeInterval(3_601)) == .ready)
        reloaded.resume()
        #expect(status(reloaded, at: now) == .ready)
        #expect(reloaded.nextCheck == now)
    }

    @Test func scheduleSurvivesRelaunchWithoutResettingInterval() throws {
        var schedule = ScanSchedule(now: now, intervalHours: 4)
        schedule.started(at: now)
        let restored = try JSONDecoder().decode(ScanSchedule.self, from: JSONEncoder().encode(schedule))
        #expect(restored.nextCheck == now.addingTimeInterval(300))
        #expect(status(restored, at: now.addingTimeInterval(301)) == .ready)
    }

    @Test func firstDueDateIsSavedBeforeAnyScanOrPropertyMutation() throws {
        let suite = "MacCleanupScheduleTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = ScanSchedule.loadOrCreate(in: defaults, key: "schedule", now: now, intervalHours: 4)
        let second = ScanSchedule.loadOrCreate(in: defaults, key: "schedule", now: now.addingTimeInterval(3600), intervalHours: 4)
        #expect(second.nextCheck == first.nextCheck)
        #expect(defaults.data(forKey: "schedule") != nil)
    }
}
