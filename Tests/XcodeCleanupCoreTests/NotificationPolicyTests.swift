//
//  NotificationPolicyTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import Foundation
import Testing
@testable import XcodeCleanupCore

struct NotificationPolicyTests {
    private let day = Date(timeIntervalSince1970: 86_400)
    private var now: Date { day.addingTimeInterval(12 * 3600) }
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = .gmt
        return value
    }
    private var preferences: CleanupPreferences {
        var value = CleanupPreferences()
        value.notificationsEnabled = true
        value.scheduledChecksEnabled = true
        value.budgetAlertsEnabled = true
        value.projectPolicies["project"] = ProjectRetentionPolicy(maximumBytes: 100)
        return value
    }

    private func scan(id: String = "second", at date: Date? = nil, bytes: UInt64 = 1_073_741_824,
                      accepted: Bool = true, complete: Bool = true, scheduled: Bool = true,
                      current: Bool = true) -> CleanupNotificationScan {
        CleanupNotificationScan(id: id, completedAt: date ?? now, eligibleBytes: bytes,
            isAccepted: accepted, isComplete: complete, isScheduled: scheduled, isDiscoveryCurrent: current)
    }

    private func workspace(id: String = "project", bytes: UInt64? = 101, budget: UInt64? = 100,
                           keepLatest: Int = 2, path: String? = nil) -> TestProductWorkspace {
        TestProductWorkspace(id: id, provider: "tests", name: "Fixture Project", path: path ?? "/fixture/\(id)",
            bytes: bytes, keepLatest: keepLatest, minimumAgeHours: 24, maximumBytes: budget,
            eligibleBytes: 0, remainingBytes: bytes)
    }

    private func crossingState(at date: Date? = nil) -> CleanupNotificationState {
        let date = date ?? now
        var state = CleanupNotificationState()
        state.observeWorkspaces([workspace(bytes: 100)], scanID: "first", scope: "scope",
            observedAt: date.addingTimeInterval(-3600), isComplete: true)
        state.observeWorkspaces([workspace()], scanID: "second", scope: "scope", observedAt: date, isComplete: true)
        return state
    }

    private func decisions(_ state: CleanupNotificationState = CleanupNotificationState(),
                           preferences value: CleanupPreferences? = nil, freeBytes: UInt64? = nil,
                           scan reading: CleanupNotificationScan? = nil, at date: Date? = nil) -> [CleanupNotificationDecision] {
        CleanupNotificationPolicy.decisions(preferences: value ?? preferences, state: state, freeBytes: freeBytes,
            scan: reading, now: date ?? now, calendar: calendar)
    }

    @Test func legacyPreferencesKeepMasterGateAndGainConservativeDefaults() throws {
        let migrated = try JSONDecoder().decode(CleanupPreferences.self,
            from: Data(#"{"notificationsEnabled":true,"scheduledChecksEnabled":true,"notificationCooldownHours":12}"#.utf8))
        #expect(migrated.notificationsEnabled)
        #expect(migrated.scheduledChecksEnabled)
        #expect(migrated.lowSpaceAlertsEnabled)
        #expect(migrated.cleanupAlertsEnabled)
        #expect(!migrated.budgetAlertsEnabled)
        #expect(!migrated.quietHoursEnabled)
        #expect(migrated.quietHoursStartHour == 22)
        #expect(migrated.quietHoursEndHour == 8)
        #expect(migrated.minimumCleanupSuggestionGB == 1)
        #expect(migrated.notificationCooldownHours == 12)
        #expect(!CleanupPreferences().notificationsEnabled)
        #expect(try JSONDecoder().decode(CleanupPreferences.self, from: Data("{}".utf8)) == CleanupPreferences())
    }

    @Test func newPreferencesRoundTripWithoutInvalidatingDiscovery() throws {
        var value = CleanupPreferences()
        value.lowSpaceAlertsEnabled = false
        value.cleanupAlertsEnabled = false
        value.budgetAlertsEnabled = true
        value.quietHoursEnabled = true
        value.quietHoursStartHour = 10
        value.quietHoursEndHour = 14
        value.minimumCleanupSuggestionGB = 5
        #expect(try JSONDecoder().decode(CleanupPreferences.self, from: JSONEncoder().encode(value)) == value)
        #expect(value.hasSameDiscoveryPolicy(as: CleanupPreferences()))
    }

    @Test func extremePreferencesNormalizeWithoutOverflow() {
        var value = preferences
        value.quietHoursStartHour = .min
        value.quietHoursEndHour = .max
        value.minimumCleanupSuggestionGB = .max
        value.notificationCooldownHours = .max
        #expect(value.normalized.quietHoursStartHour == 0)
        #expect(value.normalized.quietHoursEndHour == 23)
        #expect(value.normalized.minimumCleanupSuggestionGB == 500)
        #expect(value.normalized.notificationCooldownHours == 168)
        value.minimumCleanupSuggestionGB = .min
        #expect(value.normalized.minimumCleanupSuggestionGB == 1)
        #expect(!StorageCheckPolicy.notificationIsDue(now: now, lastSent: now, cooldownHours: .max))
    }

    @Test(arguments: [(22, 8, 21, false), (22, 8, 22, true), (22, 8, 0, true), (22, 8, 7, true),
                      (22, 8, 8, false), (9, 17, 8, false), (9, 17, 9, true), (9, 17, 16, true),
                      (9, 17, 17, false), (8, 8, 8, false), (8, 8, 0, false)])
    func quietHoursRespectLocalBoundaries(start: Int, end: Int, hour: Int, expected: Bool) {
        var value = preferences
        value.quietHoursEnabled = true
        value.quietHoursStartHour = start
        value.quietHoursEndHour = end
        #expect(CleanupNotificationPolicy.isQuietHour(now: day.addingTimeInterval(Double(hour * 3600)),
            preferences: value, calendar: calendar) == expected)
    }

    @Test func quietHoursUseInjectedCalendarAndCanBeDisabled() throws {
        var value = preferences
        value.quietHoursEnabled = true
        var local = calendar
        local.timeZone = try #require(TimeZone(secondsFromGMT: 11 * 3600))
        #expect(CleanupNotificationPolicy.isQuietHour(now: now, preferences: value, calendar: local))
        #expect(!CleanupNotificationPolicy.isQuietHour(now: now, preferences: value, calendar: calendar))
        value.quietHoursEnabled = false
        #expect(!CleanupNotificationPolicy.isQuietHour(now: now, preferences: value, calendar: local))
    }

    @Test(arguments: [(UInt64(1_073_741_823), false), (UInt64(1_073_741_824), true), (UInt64.max, true)])
    func cleanupThresholdIsInclusive(bytes: UInt64, expected: Bool) {
        #expect(decisions(scan: scan(bytes: bytes)).contains { $0.kind == .cleanupOpportunity } == expected)
    }

    @Test(arguments: [nil, UInt64(20 * 1_073_741_824), UInt64.max])
    func unknownOrSufficientSpaceDoesNotWarn(bytes: UInt64?) {
        #expect(decisions(freeBytes: bytes).isEmpty)
    }

    @Test func lowSpaceBypassesQuietHoursAndUnrelatedCooldownsWithoutScan() {
        var value = preferences
        value.quietHoursEnabled = true
        let quiet = day.addingTimeInterval(23 * 3600)
        let state = CleanupNotificationState(lastCleanupSentAt: quiet)
        #expect(decisions(state, preferences: value, freeBytes: 2_000_000_000, at: quiet).map(\.kind) == [.lowSpace])
        let lowSpaceState = CleanupNotificationState(lastLowSpaceSentAt: now)
        #expect(decisions(lowSpaceState, freeBytes: 2_000_000_000, scan: scan()).map(\.kind) == [.cleanupOpportunity])
    }

    @Test(arguments: [(nil, []), (0, [.criticalSpace]),
                      (999_999_999, [.criticalSpace]), (1_000_000_000, [.lowSpace]),
                      (1_000_000_001, [.lowSpace])] as [(UInt64?, [CleanupNotificationKind])])
    func criticalThresholdIsStrictlyBelowOneDecimalGB(bytes: UInt64?, expected: [CleanupNotificationKind]) {
        var state = CleanupNotificationState()
        state.observeFreeSpace(bytes)
        #expect(decisions(state, freeBytes: bytes).map(\.kind) == expected)
    }

    @Test func criticalAlertEscalatesDuringLowSpaceCooldownAndQuietHoursWithoutAScheduledScan() throws {
        let quiet = day.addingTimeInterval(23 * 3600)
        var value = preferences
        value.scheduledChecksEnabled = false
        value.quietHoursEnabled = true
        var state = CleanupNotificationState(lastLowSpaceSentAt: quiet, lastCleanupSentAt: quiet)
        state.observeFreeSpace(950_000_000)
        let proposed = decisions(state, preferences: value, freeBytes: 950_000_000, at: quiet)
        #expect(proposed.map(\.kind) == [.criticalSpace])
        let critical = try #require(proposed.first)
        #expect(critical.bytes == 950_000_000)
        #expect(critical.thresholdBytes == 1_000_000_000)
        // Preview or a failed delivery does not consume the episode.
        state.observeFreeSpace(950_000_000)
        #expect(decisions(state, preferences: value, freeBytes: 950_000_000, at: quiet) == proposed)
    }

    @Test func deliveredCriticalEpisodePersistsUntilMeasuredRecovery() throws {
        let legacy = Data(#"{"lastLowSpaceSentAt":-978307200,"lastCleanupScanID":"legacy-scan"}"#.utf8)
        var state = try JSONDecoder().decode(CleanupNotificationState.self, from: legacy)
        #expect(state.lastLowSpaceSentAt == Date(timeIntervalSince1970: 0))
        #expect(state.lastCleanupScanID == "legacy-scan")
        state.observeFreeSpace(0)
        let critical = try #require(decisions(state, freeBytes: 0).first)
        state.recordSuccessfulDelivery(critical, at: now)
        #expect(decisions(state, freeBytes: 0, scan: scan()).map(\.kind) == [.cleanupOpportunity])
        state = try JSONDecoder().decode(CleanupNotificationState.self, from: JSONEncoder().encode(state))
        let afterCooldown = now.addingTimeInterval(7 * 24 * 3600)
        state.observeFreeSpace(nil)
        #expect(decisions(state, freeBytes: nil, at: afterCooldown).isEmpty)
        state.observeFreeSpace(100)
        #expect(decisions(state, freeBytes: 100, at: afterCooldown).isEmpty)
        state.observeFreeSpace(1_000_000_000)
        #expect(decisions(state, freeBytes: 1_000_000_000, at: afterCooldown).map(\.kind) == [.lowSpace])
        state.observeFreeSpace(0)
        let next = try #require(decisions(state, freeBytes: 0, at: afterCooldown).first)
        #expect(next.kind == .criticalSpace)
        #expect(next.id != critical.id)
    }

    @Test func immediateRecoverySuppressesOrdinaryWarningButNextCriticalEpisodeStillAlerts() throws {
        var state = CleanupNotificationState()
        state.observeFreeSpace(0)
        let first = try #require(decisions(state, freeBytes: 0).first)
        state.recordSuccessfulDelivery(first, at: now)
        state.observeFreeSpace(1_000_000_000)
        #expect(decisions(state, freeBytes: 1_000_000_000).isEmpty)
        state.observeFreeSpace(10)
        #expect(decisions(state, freeBytes: 10).map(\.kind) == [.criticalSpace])
    }

    @Test func staleSuccessfulCriticalDeliveryCannotConsumeNewEpisode() throws {
        var state = CleanupNotificationState()
        state.observeFreeSpace(0)
        let old = try #require(decisions(state, freeBytes: 0).first)
        state.observeFreeSpace(.max)
        state.recordSuccessfulDelivery(old, at: now)
        #expect(state.lastLowSpaceSentAt == nil)
        state.observeFreeSpace(0)
        state.recordSuccessfulDelivery(old, at: now)
        let next = try #require(decisions(state, freeBytes: 0).first)
        #expect(next.kind == .criticalSpace)
        #expect(next.id != old.id)
        #expect(state.lastLowSpaceSentAt == nil)
    }

    @Test func successfulDeliveryAloneConsumesIndependentCooldownAndScan() throws {
        var state = CleanupNotificationState()
        let ordinaryLow: UInt64 = 2_000_000_000
        let proposed = decisions(state, freeBytes: ordinaryLow, scan: scan())
        let lowSpace = try #require(proposed.first { $0.kind == .lowSpace })
        let cleanup = try #require(proposed.first { $0.kind == .cleanupOpportunity })
        // A failed delivery does not invoke recordSuccessfulDelivery.
        #expect(decisions(state, freeBytes: ordinaryLow, scan: scan()) == proposed)
        #expect(state.lastLowSpaceSentAt == nil)
        #expect(state.lastCleanupSentAt == nil)
        state.recordSuccessfulDelivery(lowSpace, at: now)
        #expect(decisions(state, freeBytes: ordinaryLow, scan: scan()).map(\.kind) == [.cleanupOpportunity])
        state.recordSuccessfulDelivery(cleanup, at: now)
        #expect(decisions(state, freeBytes: ordinaryLow, scan: scan()).isEmpty)
        let later = now.addingTimeInterval(6 * 3600)
        #expect(decisions(state, freeBytes: ordinaryLow, scan: scan(id: "third", at: later), at: later).count == 2)
        #expect(decisions(state, scan: scan(at: later), at: later).isEmpty)
    }

    @Test(arguments: [(false, true, true, true), (true, false, true, true),
                      (true, true, false, true), (true, true, true, false)])
    func cleanupRequiresAcceptedCompleteScheduledCurrentScan(accepted: Bool, complete: Bool, scheduled: Bool, current: Bool) {
        #expect(decisions(scan: scan(accepted: accepted, complete: complete, scheduled: scheduled, current: current)).isEmpty)
    }

    @Test(arguments: [-1.0, 14_401.0])
    func futureOrExpiredScanDoesNotSupportRoutineAlerts(age: TimeInterval) {
        #expect(decisions(crossingState(), scan: scan(at: now.addingTimeInterval(-age))).isEmpty)
    }

    @Test(arguments: [UInt64(0), 2_000_000_000])
    func masterAndPerTypeOptInsAreIndependent(freeBytes: UInt64) {
        var state = crossingState()
        state.observeFreeSpace(freeBytes)
        var value = preferences
        value.notificationsEnabled = false
        #expect(decisions(state, preferences: value, freeBytes: freeBytes, scan: scan()).isEmpty)
        value.notificationsEnabled = true
        value.lowSpaceAlertsEnabled = false
        value.cleanupAlertsEnabled = false
        value.budgetAlertsEnabled = false
        #expect(decisions(state, preferences: value, freeBytes: freeBytes, scan: scan()).isEmpty)
        value.budgetAlertsEnabled = true
        #expect(decisions(state, preferences: value, freeBytes: freeBytes, scan: scan()).map(\.kind) == [.workspaceBudget])
        value.budgetAlertsEnabled = false
        value.cleanupAlertsEnabled = true
        value.scheduledChecksEnabled = false
        #expect(decisions(state, preferences: value, scan: scan()).isEmpty)
    }

    @Test func budgetNeedsTwoComparableMeasurementsAndDedupesUntilRecovery() throws {
        var state = CleanupNotificationState()
        state.observeWorkspaces([workspace()], scanID: "first", scope: "scope", observedAt: now, isComplete: true)
        #expect(decisions(state, scan: scan(id: "first", bytes: 0)).isEmpty)
        state.observeWorkspaces([workspace(bytes: 100)], scanID: "below", scope: "scope", observedAt: now, isComplete: true)
        state.observeWorkspaces([workspace()], scanID: "second", scope: "scope", observedAt: now, isComplete: true)
        let decision = try #require(decisions(state, scan: scan(bytes: 0)).first)
        #expect(decision.kind == .workspaceBudget)
        #expect(decision.workspaceID == "project")
        #expect(decision.bytes == 101)
        #expect(decision.thresholdBytes == 100)
        state.recordSuccessfulDelivery(decision, at: now)
        #expect(decisions(state, scan: scan(bytes: 0)).isEmpty)
        state.observeWorkspaces([workspace(bytes: 150)], scanID: "above-again", scope: "scope", observedAt: now, isComplete: true)
        #expect(decisions(state, scan: scan(id: "above-again", bytes: 0)).isEmpty)
        state.observeWorkspaces([workspace(bytes: 99)], scanID: "recovered", scope: "scope", observedAt: now, isComplete: true)
        state.observeWorkspaces([workspace()], scanID: "recrossed", scope: "scope", observedAt: now, isComplete: true)
        #expect(decisions(state, scan: scan(id: "recrossed", bytes: 0)).map(\.kind) == [.workspaceBudget])
    }

    @Test func quietHoursAndFailedDeliveryLeaveCrossingPending() throws {
        var value = preferences
        value.quietHoursEnabled = true
        let quiet = day.addingTimeInterval(7 * 3600)
        var state = crossingState(at: quiet)
        let reading = scan(at: quiet, bytes: 0, scheduled: false)
        #expect(decisions(state, preferences: value, scan: reading, at: quiet).isEmpty)
        let later = quiet.addingTimeInterval(3600)
        let proposed = decisions(state, preferences: value, scan: reading, at: later)
        let decision = try #require(proposed.first)
        #expect(decision.kind == .workspaceBudget)
        #expect(decisions(state, preferences: value, scan: reading, at: later) == proposed)
        state.recordSuccessfulDelivery(decision, at: later)
        #expect(decisions(state, preferences: value, scan: reading, at: later).isEmpty)
    }

    @Test func routineCooldownDefersNewScanWithoutConsumingIt() {
        let state = CleanupNotificationState(lastCleanupSentAt: now.addingTimeInterval(-5 * 3600))
        let reading = scan()
        #expect(decisions(state, scan: reading).isEmpty)
        #expect(decisions(state, scan: reading, at: now.addingTimeInterval(3600)).map(\.kind) == [.cleanupOpportunity])
    }

    @Test(arguments: ["unknown", "missing", "incomplete", "budget", "retention", "scope", "path", "duplicate"])
    func gapsAndPolicyChangesCannotCreateBudgetCrossings(change: String) {
        var state = CleanupNotificationState()
        state.observeWorkspaces([workspace(bytes: 50)], scanID: "first", scope: "scope", observedAt: now, isComplete: true)
        var middle = [workspace(bytes: 50)]
        var scope = "scope"
        var complete = true
        switch change {
        case "unknown": middle = [workspace(bytes: nil)]
        case "missing": middle = []
        case "incomplete": complete = false
        case "budget": middle = [workspace(bytes: 50, budget: 40)]
        case "retention": middle = [workspace(bytes: 50, keepLatest: 3)]
        case "scope": scope = "changed"
        case "path": middle = [workspace(bytes: 50, path: "/another/project")]
        case "duplicate": middle = [workspace(bytes: 50), workspace(bytes: 50)]
        default: break
        }
        state.observeWorkspaces(middle, scanID: "middle", scope: scope, observedAt: now, isComplete: complete)
        state.observeWorkspaces([workspace()], scanID: "second", scope: "scope", observedAt: now, isComplete: true)
        #expect(decisions(state, scan: scan(bytes: 0)).isEmpty)
    }

    @Test func pendingBudgetRequiresCurrentCompleteAuthorityAndCurrentPolicy() {
        let state = crossingState()
        #expect(decisions(state).isEmpty)
        #expect(decisions(state, scan: scan(id: "different", bytes: 0)).isEmpty)
        #expect(decisions(state, scan: scan(bytes: 0, accepted: false)).isEmpty)
        #expect(decisions(state, scan: scan(bytes: 0, complete: false)).isEmpty)
        #expect(decisions(state, scan: scan(bytes: 0, current: false)).isEmpty)
        var value = preferences
        value.projectPolicies["project"]?.maximumBytes = 50
        #expect(decisions(state, preferences: value, scan: scan(bytes: 0)).isEmpty)
        value = preferences
        value.invalidProjectPolicyIDs = ["project"]
        #expect(decisions(state, preferences: value, scan: scan(bytes: 0)).isEmpty)
    }

    @Test func pendingCrossingSurvivesLaterAboveMeasurementAndPersistence() throws {
        var state = crossingState()
        state.observeWorkspaces([workspace(bytes: 200)], scanID: "third", scope: "scope", observedAt: now, isComplete: true)
        let restored = try JSONDecoder().decode(CleanupNotificationState.self, from: JSONEncoder().encode(state))
        #expect(restored == state)
        #expect(decisions(restored, scan: scan(id: "third", bytes: 0)).map(\.kind) == [.workspaceBudget])
        state.invalidateWorkspaceObservations()
        #expect(state.workspaceObservationCount == 0)
    }

    @Test func workspaceDeliveryDoesNotConsumeAnotherWorkspaceOrNewCrossing() throws {
        var value = preferences
        value.projectPolicies["other"] = ProjectRetentionPolicy(maximumBytes: 100)
        var state = CleanupNotificationState()
        state.observeWorkspaces([workspace(bytes: 100), workspace(id: "other", bytes: 100)], scanID: "first",
            scope: "scope", observedAt: now, isComplete: true)
        state.observeWorkspaces([workspace(), workspace(id: "other")], scanID: "second",
            scope: "scope", observedAt: now, isComplete: true)
        let first = try #require(decisions(state, preferences: value, scan: scan(bytes: 0)).first { $0.workspaceID == "project" })
        state.recordSuccessfulDelivery(first, at: now)
        #expect(decisions(state, preferences: value, scan: scan(bytes: 0)).map(\.workspaceID) == ["other"])
        state.observeWorkspaces([workspace(bytes: 100)], scanID: "recovered", scope: "scope", observedAt: now, isComplete: true)
        state.observeWorkspaces([workspace()], scanID: "new-crossing", scope: "scope", observedAt: now, isComplete: true)
        state.recordSuccessfulDelivery(first, at: now)
        #expect(decisions(state, scan: scan(id: "new-crossing", bytes: 0)).count == 1)
    }

    @Test func boundedStateAndSaturatedTotalsRemainSafe() throws {
        var state = CleanupNotificationState()
        let workspaces = (0...CleanupNotificationState.maximumWorkspaceObservations).map {
            workspace(id: "project-\($0)", bytes: .max)
        }
        state.observeWorkspaces(workspaces, scanID: "first", scope: "scope", observedAt: now, isComplete: true)
        #expect(state.workspaceObservationCount == 2_000)
        let restored = try JSONDecoder().decode(CleanupNotificationState.self, from: JSONEncoder().encode(state))
        #expect(restored.workspaceObservationCount == 2_000)
        #expect(CleanupNotificationPolicy.totalBytes([UInt64.max, 1]) == UInt64.max)
        #expect(CleanupNotificationPolicy.totalBytes([UInt64.max, UInt64.max]) == UInt64.max)
        #expect(CleanupNotificationPolicy.totalBytes([UInt64(10), 20]) == 30)
        #expect(CleanupNotificationPolicy.totalBytes([UInt64]()) == 0)
    }
}
