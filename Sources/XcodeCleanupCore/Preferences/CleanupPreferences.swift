//
//  CleanupPreferences.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import Foundation

/// Preferences affect discovery, never grant permission to mutate files.
public struct CleanupPreferences: Codable, Equatable, Sendable {
    public var showMenuBarSpace = true
    public var scheduledChecksEnabled = false
    public var checkIntervalHours = 4
    public var notificationsEnabled = false
    public var lowSpaceAlertsEnabled = true
    public var cleanupAlertsEnabled = true
    public var budgetAlertsEnabled = false
    public var quietHoursEnabled = false
    public var quietHoursStartHour = 22
    public var quietHoursEndHour = 8
    public var minimumCleanupSuggestionGB = 1
    public var lowSpaceThresholdGB = 20
    public var notificationCooldownHours = 6
    public var keepLatestTestBundles = 2
    public var minimumTestBundleAgeHours = 24
    public var excludedPaths: [String] = []
    /// Optional additional Xcode roots selected by the user. Never used as deletion targets.
    public var customDerivedDataRoot: String?
    public var customArchivesRoot: String?
    public var projectPolicies: [String: ProjectRetentionPolicy] = [:]
    public var invalidProjectPolicyIDs: [String] = []

    public init() {}

    // New preferences must not reset enabled checks/notifications on upgrade.
    enum CodingKeys: String, CodingKey {
        case showMenuBarSpace, scheduledChecksEnabled, checkIntervalHours, notificationsEnabled
        case lowSpaceThresholdGB, notificationCooldownHours, keepLatestTestBundles
        case lowSpaceAlertsEnabled, cleanupAlertsEnabled, budgetAlertsEnabled
        case quietHoursEnabled, quietHoursStartHour, quietHoursEndHour, minimumCleanupSuggestionGB
        case minimumTestBundleAgeHours, excludedPaths, projectPolicies, invalidProjectPolicyIDs
        case customDerivedDataRoot, customArchivesRoot
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        showMenuBarSpace = try values.decodeIfPresent(Bool.self, forKey: .showMenuBarSpace) ?? showMenuBarSpace
        scheduledChecksEnabled = try values.decodeIfPresent(Bool.self, forKey: .scheduledChecksEnabled) ?? scheduledChecksEnabled
        checkIntervalHours = try values.decodeIfPresent(Int.self, forKey: .checkIntervalHours) ?? checkIntervalHours
        notificationsEnabled = try values.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? notificationsEnabled
        lowSpaceAlertsEnabled = try values.decodeIfPresent(Bool.self, forKey: .lowSpaceAlertsEnabled) ?? lowSpaceAlertsEnabled
        cleanupAlertsEnabled = try values.decodeIfPresent(Bool.self, forKey: .cleanupAlertsEnabled) ?? cleanupAlertsEnabled
        budgetAlertsEnabled = try values.decodeIfPresent(Bool.self, forKey: .budgetAlertsEnabled) ?? budgetAlertsEnabled
        quietHoursEnabled = try values.decodeIfPresent(Bool.self, forKey: .quietHoursEnabled) ?? quietHoursEnabled
        quietHoursStartHour = try values.decodeIfPresent(Int.self, forKey: .quietHoursStartHour) ?? quietHoursStartHour
        quietHoursEndHour = try values.decodeIfPresent(Int.self, forKey: .quietHoursEndHour) ?? quietHoursEndHour
        minimumCleanupSuggestionGB = try values.decodeIfPresent(Int.self, forKey: .minimumCleanupSuggestionGB) ?? minimumCleanupSuggestionGB
        lowSpaceThresholdGB = try values.decodeIfPresent(Int.self, forKey: .lowSpaceThresholdGB) ?? lowSpaceThresholdGB
        notificationCooldownHours = try values.decodeIfPresent(Int.self, forKey: .notificationCooldownHours) ?? notificationCooldownHours
        keepLatestTestBundles = try values.decodeIfPresent(Int.self, forKey: .keepLatestTestBundles) ?? keepLatestTestBundles
        minimumTestBundleAgeHours = try values.decodeIfPresent(Int.self, forKey: .minimumTestBundleAgeHours) ?? minimumTestBundleAgeHours
        excludedPaths = try values.decodeIfPresent([String].self, forKey: .excludedPaths) ?? []
        customDerivedDataRoot = try values.decodeIfPresent(String.self, forKey: .customDerivedDataRoot)
        customArchivesRoot = try values.decodeIfPresent(String.self, forKey: .customArchivesRoot)
        invalidProjectPolicyIDs = try values.decodeIfPresent([String].self, forKey: .invalidProjectPolicyIDs) ?? []
        if values.contains(.projectPolicies), !(try values.decodeNil(forKey: .projectPolicies)) {
            if let projects = try? values.nestedContainer(keyedBy: ProjectKey.self, forKey: .projectPolicies) {
                for key in projects.allKeys {
                    if let policy = try? projects.decode(ProjectRetentionPolicy.self, forKey: key) {
                        projectPolicies[key.stringValue] = policy
                    } else {
                        invalidProjectPolicyIDs.append(key.stringValue)
                    }
                }
            } else {
                invalidProjectPolicyIDs.append("invalid-project-policy-storage")
            }
        }
        invalidProjectPolicyIDs = Array(Set(invalidProjectPolicyIDs)).sorted()
    }

    public var normalized: Self {
        var value = self
        value.checkIntervalHours = min(24, max(1, checkIntervalHours))
        value.lowSpaceThresholdGB = min(500, max(1, lowSpaceThresholdGB))
        value.notificationCooldownHours = min(168, max(1, notificationCooldownHours))
        value.quietHoursStartHour = min(23, max(0, quietHoursStartHour))
        value.quietHoursEndHour = min(23, max(0, quietHoursEndHour))
        value.minimumCleanupSuggestionGB = min(500, max(1, minimumCleanupSuggestionGB))
        value.keepLatestTestBundles = min(100, max(0, keepLatestTestBundles))
        value.minimumTestBundleAgeHours = min(8760, max(1, minimumTestBundleAgeHours))
        value.projectPolicies = projectPolicies.mapValues(\.normalized)
        value.excludedPaths = Array(Set(excludedPaths.filter { $0.hasPrefix("/") }.map {
            URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path
        })).sorted()
        return value
    }

    public var auditArguments: [String] {
        let value = normalized
        var arguments = [
            "--test-products-keep-latest", String(value.keepLatestTestBundles),
            "--test-products-min-age-hours", String(value.minimumTestBundleAgeHours)
        ]
        for path in value.excludedPaths { arguments += ["--exclude-path", path] }
        if let path = value.customDerivedDataRoot { arguments += ["--derived-data-root", path] }
        if let path = value.customArchivesRoot { arguments += ["--archives-root", path] }
        if !value.projectPolicies.isEmpty {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            // The dictionary contains only concrete Codable value types.
            if let data = try? encoder.encode(value.projectPolicies), let json = String(data: data, encoding: .utf8) {
                arguments += ["--test-products-project-policies", json]
            }
        }
        return arguments
    }

    public func policy(for workspaceID: String) -> ProjectRetentionPolicy {
        projectPolicies[workspaceID]?.normalized ?? ProjectRetentionPolicy(
            keepLatest: normalized.keepLatestTestBundles, minimumAgeHours: normalized.minimumTestBundleAgeHours
        )
    }

    public func hasSameDiscoveryPolicy(as other: Self) -> Bool {
        invalidProjectPolicyIDs == other.invalidProjectPolicyIDs && auditArguments == other.auditArguments
    }

    public func excludes(path: String?) -> Bool {
        guard let path else { return false }
        let candidate = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        return normalized.excludedPaths.contains { excluded in
            Self.contains(excluded, candidate) || Self.contains(candidate, excluded)
        }
    }

    private static func contains(_ parent: String, _ child: String) -> Bool {
        child == parent || child.hasPrefix(parent == "/" ? "/" : parent + "/")
    }
}

private struct ProjectKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

public struct ProjectRetentionPolicy: Codable, Equatable, Sendable {
    public var keepLatest: Int
    public var minimumAgeHours: Int
    public var maximumBytes: UInt64?

    public init(keepLatest: Int = 2, minimumAgeHours: Int = 24, maximumBytes: UInt64? = nil) {
        self.keepLatest = keepLatest
        self.minimumAgeHours = minimumAgeHours
        self.maximumBytes = maximumBytes
    }

    public var normalized: Self {
        Self(keepLatest: min(100, max(0, keepLatest)), minimumAgeHours: min(8760, max(1, minimumAgeHours)),
             maximumBytes: maximumBytes.map { min(1_125_899_906_842_624, max(1, $0)) })
    }

    enum CodingKeys: String, CodingKey {
        case keepLatest = "keep_latest"
        case minimumAgeHours = "minimum_age_hours"
        case maximumBytes = "maximum_bytes"
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(keepLatest, forKey: .keepLatest)
        try values.encode(minimumAgeHours, forKey: .minimumAgeHours)
        try values.encode(maximumBytes, forKey: .maximumBytes)
    }
}

/// Pure, clock-injected decisions keep scheduling and alert throttling testable.
public enum StorageCheckPolicy {
    public static func notificationIsDue(now: Date, lastSent: Date?, cooldownHours: Int) -> Bool {
        guard let lastSent else { return true }
        return now.timeIntervalSince(lastSent) >= TimeInterval(min(168, max(1, cooldownHours)) * 3600)
    }

    public static func isLowSpace(freeBytes: UInt64?, thresholdGB: Int) -> Bool {
        guard let freeBytes else { return false }
        return freeBytes < UInt64(min(500, max(1, thresholdGB))) * 1_073_741_824
    }

    public static func shouldCheck(
        enabled: Bool, now: Date, nextCheck: Date, isBusy: Bool,
        hasSelection: Bool, isPresentingPrompt: Bool, appIsActive: Bool
    ) -> Bool {
        enabled && now >= nextCheck && !isBusy && !hasSelection && !isPresentingPrompt && !appIsActive
    }
}
