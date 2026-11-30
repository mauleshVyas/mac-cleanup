//
//  CleanupPreferencesTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import Foundation
import Testing
@testable import XcodeCleanupCore

struct CleanupPreferencesTests {
    @Test func customXcodeRootsRoundTripAndInvalidatePreviousScan() throws {
        var settings = try JSONDecoder().decode(CleanupPreferences.self, from: Data("{}".utf8))
        #expect(settings.customDerivedDataRoot == nil && settings.customArchivesRoot == nil)
        let before = settings
        settings.customDerivedDataRoot = "/Users/fixture/My Builds"
        settings.customArchivesRoot = "/Volumes/Developer/Archive Collection"
        #expect(!settings.hasSameDiscoveryPolicy(as: before))
        #expect(settings.auditArguments.suffix(4) == ["--derived-data-root", "/Users/fixture/My Builds",
                                                      "--archives-root", "/Volumes/Developer/Archive Collection"])
        #expect(try JSONDecoder().decode(CleanupPreferences.self, from: JSONEncoder().encode(settings)) == settings)
        settings.customArchivesRoot = nil
        #expect(!settings.auditArguments.contains("--archives-root"))
    }
    @Test func conservativeDefaultsDoNotEnableBackgroundActions() throws {
        let value = CleanupPreferences()
        #expect(!value.scheduledChecksEnabled)
        #expect(!value.notificationsEnabled)
        #expect(value.keepLatestTestBundles == 2)
        #expect(value.minimumTestBundleAgeHours == 24)
        #expect(try JSONDecoder().decode(CleanupPreferences.self, from: JSONEncoder().encode(value)) == value)
    }

    @Test func policyNormalizesValuesAndSeparatesDiscoveryFromPresentation() {
        var value = CleanupPreferences()
        value.showMenuBarSpace = false
        value.notificationsEnabled = true
        #expect(value.hasSameDiscoveryPolicy(as: CleanupPreferences()))
        value.minimumTestBundleAgeHours = -100
        value.keepLatestTestBundles = -3
        #expect(value.normalized.minimumTestBundleAgeHours == 1)
        #expect(value.normalized.keepLatestTestBundles == 0)
        #expect(!value.hasSameDiscoveryPolicy(as: CleanupPreferences()))
        #expect(!value.auditArguments.contains("apply"))
    }

    @Test func exclusionsRespectComponentsAndProtectParentCandidates() {
        var value = CleanupPreferences()
        value.excludedPaths = ["/Users/fixture/cache/keep", "/Users/fixture/cache/keep", "relative"]
        #expect(value.normalized.excludedPaths.count == 1)
        #expect(value.excludes(path: "/Users/fixture/cache"))
        #expect(value.excludes(path: "/Users/fixture/cache/keep"))
        #expect(value.excludes(path: "/Users/fixture/cache/keep/child"))
        #expect(!value.excludes(path: "/Users/fixture/cache/keep-other"))
        #expect(!value.excludes(path: nil))
    }

    @Test func lowSpaceUsesKnownReadingsAndCooldownPersistsAcrossRecovery() {
        let now = Date(timeIntervalSince1970: 100_000)
        #expect(!StorageCheckPolicy.isLowSpace(freeBytes: nil, thresholdGB: 20))
        #expect(StorageCheckPolicy.isLowSpace(freeBytes: 0, thresholdGB: 20))
        #expect(!StorageCheckPolicy.isLowSpace(freeBytes: 20 * 1_073_741_824, thresholdGB: 20))
        #expect(StorageCheckPolicy.notificationIsDue(now: now, lastSent: nil, cooldownHours: 6))
        #expect(!StorageCheckPolicy.notificationIsDue(now: now, lastSent: now, cooldownHours: 6))
        #expect(!StorageCheckPolicy.notificationIsDue(now: now, lastSent: now.addingTimeInterval(100), cooldownHours: 6))
        #expect(StorageCheckPolicy.notificationIsDue(now: now, lastSent: now.addingTimeInterval(-21_600), cooldownHours: 6))
    }

    @Test func scheduledChecksNeverInterruptInteraction() {
        let now = Date()
        func due(enabled: Bool = true, busy: Bool = false, selection: Bool = false, prompt: Bool = false, active: Bool = false) -> Bool {
            StorageCheckPolicy.shouldCheck(enabled: enabled, now: now, nextCheck: now, isBusy: busy,
                hasSelection: selection, isPresentingPrompt: prompt, appIsActive: active)
        }
        #expect(due())
        #expect(!due(enabled: false))
        #expect(!due(busy: true))
        #expect(!due(selection: true))
        #expect(!due(prompt: true))
        #expect(!due(active: true))
        #expect(!StorageCheckPolicy.shouldCheck(enabled: true, now: now, nextCheck: now.addingTimeInterval(1),
            isBusy: false, hasSelection: false, isPresentingPrompt: false, appIsActive: false))
    }
}
