//
//  NotificationPolicy.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import Foundation

public enum CleanupNotificationKind: String, Codable, Sendable {
    case criticalSpace
    case lowSpace
    case cleanupOpportunity
    case workspaceBudget
}

/// A non-mutating delivery proposal. Only a successful delivery consumes it.
public struct CleanupNotificationDecision: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: CleanupNotificationKind
    public let bytes: UInt64
    public let thresholdBytes: UInt64
    public let workspaceID: String?
    public let workspaceName: String?
    fileprivate let eventID: String?
}

/// Authority for routine alerts belongs to one accepted, complete scan, never
/// to a cached UI total. The app revokes this authority after failure/cancellation.
public struct CleanupNotificationScan: Equatable, Sendable {
    public let id: String
    public let completedAt: Date
    public let eligibleBytes: UInt64
    public let isAccepted: Bool
    public let isComplete: Bool
    public let isScheduled: Bool
    public let isDiscoveryCurrent: Bool

    public init(id: String, completedAt: Date, eligibleBytes: UInt64, isAccepted: Bool,
                isComplete: Bool, isScheduled: Bool, isDiscoveryCurrent: Bool) {
        self.id = id
        self.completedAt = completedAt
        self.eligibleBytes = eligibleBytes
        self.isAccepted = isAccepted
        self.isComplete = isComplete
        self.isScheduled = isScheduled
        self.isDiscoveryCurrent = isDiscoveryCurrent
    }

    fileprivate func isFresh(at now: Date, intervalHours: Int) -> Bool {
        let age = now.timeIntervalSince(completedAt)
        return isAccepted && isComplete && isDiscoveryCurrent && age >= 0
            && age <= TimeInterval(intervalHours * 3600)
    }
}

/// Codable bookkeeping only; it never sends notifications or accesses storage.
/// The caller persists this after observations and confirmed deliveries.
public struct CleanupNotificationState: Codable, Equatable, Sendable {
    public static let maximumWorkspaceObservations = 2_000
    public private(set) var lastLowSpaceSentAt: Date?
    public private(set) var lastCleanupSentAt: Date?
    public private(set) var lastCleanupScanID: String?
    private var criticalSpaceEpisode: CriticalSpaceEpisode?
    private var workspaceObservations: [String: WorkspaceBudgetObservation] = [:]

    public init(lastLowSpaceSentAt: Date? = nil, lastCleanupSentAt: Date? = nil) {
        self.lastLowSpaceSentAt = lastLowSpaceSentAt
        self.lastCleanupSentAt = lastCleanupSentAt
    }

    public var workspaceObservationCount: Int { workspaceObservations.count }

    enum CodingKeys: String, CodingKey {
        case lastLowSpaceSentAt, lastCleanupSentAt, lastCleanupScanID, workspaceObservations, criticalSpaceEpisode
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        lastLowSpaceSentAt = try values.decodeIfPresent(Date.self, forKey: .lastLowSpaceSentAt)
        lastCleanupSentAt = try values.decodeIfPresent(Date.self, forKey: .lastCleanupSentAt)
        lastCleanupScanID = try values.decodeIfPresent(String.self, forKey: .lastCleanupScanID)
        criticalSpaceEpisode = try values.decodeIfPresent(CriticalSpaceEpisode.self, forKey: .criticalSpaceEpisode)
        let decoded = try values.decodeIfPresent([String: WorkspaceBudgetObservation].self, forKey: .workspaceObservations) ?? [:]
        for id in decoded.keys.sorted().prefix(Self.maximumWorkspaceObservations) {
            guard let observation = decoded[id], observation.workspace.id == id else { continue }
            workspaceObservations[id] = observation
        }
    }

    /// Record actual capacity readings before evaluating notifications. Unknown readings
    /// cannot prove recovery, and previews must not start or rearm an episode.
    public mutating func observeFreeSpace(_ bytes: UInt64?) {
        guard let bytes else { return }
        if bytes >= CleanupNotificationPolicy.criticalSpaceBytes {
            criticalSpaceEpisode = nil
        } else if criticalSpaceEpisode == nil {
            criticalSpaceEpisode = CriticalSpaceEpisode(id: UUID(), delivered: false)
        }
    }

    fileprivate func criticalSpaceDecision(freeBytes: UInt64) -> CleanupNotificationDecision? {
        guard let episode = criticalSpaceEpisode, !episode.delivered else { return nil }
        return CleanupNotificationDecision(id: "criticalSpace:\(episode.id.uuidString)", kind: .criticalSpace,
            bytes: freeBytes, thresholdBytes: CleanupNotificationPolicy.criticalSpaceBytes,
            workspaceID: nil, workspaceName: nil, eventID: episode.id.uuidString)
    }

    /// Call only for an accepted scan. `scope` identifies the complete discovery
    /// policy. Missing, duplicate, unknown and incomplete readings cannot bridge
    /// a budget crossing; a changed budget/policy establishes a new baseline.
    public mutating func observeWorkspaces(_ workspaces: [TestProductWorkspace], scanID: String,
                                          scope: String, observedAt: Date, isComplete: Bool) {
        guard isComplete else {
            workspaceObservations.removeAll()
            return
        }
        let counts = Dictionary(workspaces.map { ($0.id, 1) }, uniquingKeysWith: +)
        var updated: [String: WorkspaceBudgetObservation] = [:]
        for workspace in workspaces.sorted(by: { $0.id < $1.id }).prefix(Self.maximumWorkspaceObservations) {
            guard counts[workspace.id] == 1, let budget = workspace.maximumBytes, budget > 0,
                  let bytes = workspace.bytes else { continue }
            let previous = workspaceObservations[workspace.id]
            let comparable = previous.map {
                $0.scope == scope && $0.workspace.path == workspace.path
                    && $0.workspace.provider == workspace.provider
                    && $0.workspace.maximumBytes == budget
                    && $0.workspace.keepLatest == workspace.keepLatest
                    && $0.workspace.minimumAgeHours == workspace.minimumAgeHours
                    && $0.observedAt <= observedAt
            } ?? false
            var pendingEventID: String?
            if comparable, let previous, let previousBytes = previous.workspace.bytes, bytes > budget {
                if previousBytes <= budget, previous.scanID != scanID {
                    pendingEventID = scanID
                } else if previousBytes > budget {
                    pendingEventID = previous.pendingEventID
                }
            }
            updated[workspace.id] = WorkspaceBudgetObservation(workspace: workspace, scanID: scanID,
                scope: scope, observedAt: observedAt, pendingEventID: pendingEventID)
        }
        workspaceObservations = updated
    }

    /// Revokes comparability after an interrupted scan or discovery-policy change.
    public mutating func invalidateWorkspaceObservations() {
        workspaceObservations.removeAll()
    }

    /// Do not call on rejected, failed, or merely attempted delivery. A stale
    /// completion cannot consume a newer capacity episode or workspace crossing.
    public mutating func recordSuccessfulDelivery(_ decision: CleanupNotificationDecision, at now: Date) {
        switch decision.kind {
        case .criticalSpace:
            guard let episode = criticalSpaceEpisode, !episode.delivered,
                  episode.id.uuidString == decision.eventID else { return }
            criticalSpaceEpisode?.delivered = true
            lastLowSpaceSentAt = max(lastLowSpaceSentAt ?? now, now)
        case .lowSpace:
            lastLowSpaceSentAt = max(lastLowSpaceSentAt ?? now, now)
        case .cleanupOpportunity:
            guard lastCleanupSentAt.map({ now >= $0 }) ?? true else { return }
            lastCleanupSentAt = now
            lastCleanupScanID = decision.eventID
        case .workspaceBudget:
            guard let id = decision.workspaceID, var observation = workspaceObservations[id],
                  observation.pendingEventID == decision.eventID else { return }
            observation.pendingEventID = nil
            workspaceObservations[id] = observation
        }
    }

    fileprivate func budgetDecisions(preferences: CleanupPreferences, scan: CleanupNotificationScan) -> [CleanupNotificationDecision] {
        workspaceObservations.keys.sorted().compactMap { id in
            guard let observation = workspaceObservations[id], observation.scanID == scan.id,
                  let eventID = observation.pendingEventID, let bytes = observation.workspace.bytes,
                  let budget = observation.workspace.maximumBytes, bytes > budget,
                  !preferences.invalidProjectPolicyIDs.contains(id) else { return nil }
            let policy = preferences.policy(for: id)
            guard policy.maximumBytes == budget, policy.keepLatest == observation.workspace.keepLatest,
                  policy.minimumAgeHours == observation.workspace.minimumAgeHours else { return nil }
            return CleanupNotificationDecision(id: "workspaceBudget:\(id):\(eventID)", kind: .workspaceBudget,
                bytes: bytes, thresholdBytes: budget, workspaceID: id,
                workspaceName: observation.workspace.name, eventID: eventID)
        }
    }
}

private struct CriticalSpaceEpisode: Codable, Equatable, Sendable {
    let id: UUID
    var delivered: Bool
}

private struct WorkspaceBudgetObservation: Codable, Equatable, Sendable {
    let workspace: TestProductWorkspace
    let scanID: String
    let scope: String
    let observedAt: Date
    var pendingEventID: String?
}

/// Pure decision rules, with the clock and local calendar supplied by the caller.
public enum CleanupNotificationPolicy {
    public static let bytesPerGiB: UInt64 = 1_073_741_824
    /// Emergency capacity is one decimal GB; the configurable ordinary warning uses GiB.
    public static let criticalSpaceBytes: UInt64 = 1_000_000_000

    public static func decisions(preferences: CleanupPreferences, state: CleanupNotificationState,
                                 freeBytes: UInt64?, scan: CleanupNotificationScan?, now: Date,
                                 calendar: Calendar) -> [CleanupNotificationDecision] {
        let preferences = preferences.normalized
        guard preferences.notificationsEnabled else { return [] }
        var result: [CleanupNotificationDecision] = []
        if preferences.lowSpaceAlertsEnabled, let freeBytes {
            if freeBytes < criticalSpaceBytes {
                if let emergency = state.criticalSpaceDecision(freeBytes: freeBytes) { result.append(emergency) }
            } else if StorageCheckPolicy.isLowSpace(freeBytes: freeBytes, thresholdGB: preferences.lowSpaceThresholdGB),
                      StorageCheckPolicy.notificationIsDue(now: now, lastSent: state.lastLowSpaceSentAt,
                                                          cooldownHours: preferences.notificationCooldownHours) {
                result.append(CleanupNotificationDecision(id: "lowSpace", kind: .lowSpace, bytes: freeBytes,
                    thresholdBytes: UInt64(preferences.lowSpaceThresholdGB) * bytesPerGiB,
                    workspaceID: nil, workspaceName: nil, eventID: nil))
            }
        }
        // Low-space warnings deliberately bypass routine quiet hours, scan age,
        // and all unrelated alert cooldowns.
        guard !isQuietHour(now: now, preferences: preferences, calendar: calendar),
              let scan, scan.isFresh(at: now, intervalHours: preferences.checkIntervalHours) else { return result }
        let minimumBytes = UInt64(preferences.minimumCleanupSuggestionGB) * bytesPerGiB
        if preferences.cleanupAlertsEnabled, preferences.scheduledChecksEnabled, scan.isScheduled,
           scan.eligibleBytes >= minimumBytes, state.lastCleanupScanID != scan.id,
           StorageCheckPolicy.notificationIsDue(now: now, lastSent: state.lastCleanupSentAt,
                                               cooldownHours: preferences.notificationCooldownHours) {
            result.append(CleanupNotificationDecision(id: "cleanupOpportunity:\(scan.id)", kind: .cleanupOpportunity,
                bytes: scan.eligibleBytes, thresholdBytes: minimumBytes,
                workspaceID: nil, workspaceName: nil, eventID: scan.id))
        }
        if preferences.budgetAlertsEnabled {
            result += state.budgetDecisions(preferences: preferences, scan: scan)
        }
        return result
    }

    /// Local wall-clock hours: start is inclusive, end exclusive. Equal endpoints
    /// describe an empty interval, not an accidental all-day suppression.
    public static func isQuietHour(now: Date, preferences: CleanupPreferences, calendar: Calendar) -> Bool {
        let preferences = preferences.normalized
        guard preferences.quietHoursEnabled else { return false }
        let start = preferences.quietHoursStartHour
        let end = preferences.quietHoursEndHour
        let hour = calendar.component(.hour, from: now)
        if start < end { return hour >= start && hour < end }
        if start > end { return hour >= start || hour < end }
        return false
    }

    /// Logical estimates can saturate, but must never trap or wrap to zero.
    public static func totalBytes<S: Sequence>(_ values: S) -> UInt64 where S.Element == UInt64 {
        values.reduce(0) { total, value in
            let sum = total.addingReportingOverflow(value)
            return sum.overflow ? .max : sum.partialValue
        }
    }
}
