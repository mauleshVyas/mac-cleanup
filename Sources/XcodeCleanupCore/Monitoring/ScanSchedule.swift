//
//  ScanSchedule.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import Foundation

/// Persisted read-only scheduling. A failed attempt never consumes a full interval.
public struct ScanSchedule: Codable, Equatable, Sendable {
    public private(set) var nextCheck: Date
    public private(set) var lastAttempt: Date?
    public private(set) var lastSuccess: Date?
    public private(set) var pausedUntil: Date?
    public private(set) var failureReason: String?
    public static let retryInterval: TimeInterval = 5 * 60

    public init(now: Date, intervalHours: Int) {
        nextCheck = now.addingTimeInterval(Self.interval(intervalHours))
    }

    public static func loadOrCreate(in defaults: UserDefaults, key: String, now: Date, intervalHours: Int) -> Self {
        let restored = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
        let result = restored ?? Self(now: now, intervalHours: intervalHours)
        // Persist first due time immediately, even if no window/scan opens.
        if let data = try? JSONEncoder().encode(result) { defaults.set(data, forKey: key) }
        return result
    }

    public enum Status: Equatable, Sendable {
        case disabled, paused, waiting, appActive, selection, review, working, ready
    }

    public func status(now: Date, enabled: Bool, appIsActive: Bool, hasSelection: Bool,
                       isPresentingPrompt: Bool, isWorking: Bool) -> Status {
        guard enabled else { return .disabled }
        if let pausedUntil, pausedUntil > now { return .paused }
        if isWorking { return .working }
        guard now >= nextCheck else { return .waiting }
        if isPresentingPrompt { return .review }
        if hasSelection { return .selection }
        if appIsActive { return .appActive }
        return .ready
    }

    public mutating func started(at now: Date) {
        lastAttempt = now
        // Also bounds retries if the app exits during an attempt.
        nextCheck = now.addingTimeInterval(Self.retryInterval)
        failureReason = nil
    }

    public mutating func succeeded(at now: Date, intervalHours: Int) {
        lastSuccess = now
        nextCheck = now.addingTimeInterval(Self.interval(intervalHours))
        failureReason = nil
    }

    public mutating func deferred(at now: Date, reason: String) {
        nextCheck = now.addingTimeInterval(Self.retryInterval)
        failureReason = String(reason.prefix(1_000))
    }

    public mutating func reconfigure(at now: Date, intervalHours: Int) {
        nextCheck = now.addingTimeInterval(Self.interval(intervalHours))
        failureReason = nil
    }

    public mutating func pause(at now: Date) { pausedUntil = now.addingTimeInterval(3600) }
    public mutating func resume() { pausedUntil = nil }

    public var nextEligibleCheck: Date { max(nextCheck, pausedUntil ?? nextCheck) }

    private static func interval(_ hours: Int) -> TimeInterval { TimeInterval(min(24, max(1, hours)) * 3600) }
}
