//  ApplyResult.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import Foundation

public struct AppliedItem: Codable, Sendable {
    public let id: String
    public let result: String
    public let path: String?
}

public struct SkippedCleanupItem: Codable, Identifiable, Sendable {
    public let kind: String?
    public let id: String
    public let label: String
    public let path: String?
    public let reason: String

    init(kind: String? = nil, id: String, label: String, path: String?, reason: String) {
        self.kind = kind; self.id = id; self.label = label; self.path = path; self.reason = reason
    }
}

public struct ApplyResult: Codable, Sendable {
    public let appliedAt: String
    public let results: [AppliedItem]
    public let freeBytesBefore: UInt64?
    public let freeBytesAfter: UInt64?
    public let immediateReclaimedBytes: UInt64?
    public let note: String
    public let failure: String?
    public let skipped: [SkippedCleanupItem]?
    public let notAttemptedIDs: [String]?

    public var skippedItems: [SkippedCleanupItem] { skipped ?? [] }

    enum CodingKeys: String, CodingKey {
        case appliedAt = "applied_at"
        case results
        case freeBytesBefore = "free_bytes_before"
        case freeBytesAfter = "free_bytes_after"
        case immediateReclaimedBytes = "immediate_reclaimed_bytes"
        case note
        case failure
        case skipped
        case notAttemptedIDs = "not_attempted_ids"
    }
}

public struct ApplyOutcome: Sendable {
    public let result: ApplyResult
    public let stagedItems: [StagedTrashItem]
    public let trackingWarning: String?
}
