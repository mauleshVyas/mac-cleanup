//  TrashModels.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import Foundation

/// A read-only observation of a receipt's recorded Trash location, not approval for an action.
public enum StagedItemPresence: Sendable, Equatable {
    case present
    /// The recorded name is absent from a verified Trash directory; the item's fate is unknown.
    case missing
    case unverified
}

public struct StagedTrashItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let candidateID: String
    public let label: String
    public let path: String
    public let logicalBytes: UInt64
    public let device: UInt64
    public let inode: UInt64
    public let owner: UInt32?
    public let modifiedNanoseconds: UInt64?
    public let stagedAt: Date
    public let originalPath: String?
    public let cleanupSessionID: String?

    public init(
        candidateID: String,
        label: String,
        path: String,
        logicalBytes: UInt64,
        device: UInt64,
        inode: UInt64,
        owner: UInt32?,
        modifiedNanoseconds: UInt64?,
        stagedAt: Date,
        originalPath: String? = nil,
        cleanupSessionID: String? = nil
    ) {
        self.candidateID = candidateID
        self.label = label
        self.path = path
        self.logicalBytes = logicalBytes
        self.device = device
        self.inode = inode
        self.owner = owner
        self.modifiedNanoseconds = modifiedNanoseconds
        self.stagedAt = stagedAt
        self.originalPath = originalPath
        self.cleanupSessionID = cleanupSessionID
    }
}

public struct TrashRestoreResult: Sendable {
    public let trashPath: String
    public let restoredPath: String
}

/// Captures only the exact receipts approved in a selective Trash review.
public struct StagedTrashReview: Identifiable, Sendable {
    public let id = UUID()
    public let items: [StagedTrashItem]

    public init?(items: [StagedTrashItem]) {
        guard !items.isEmpty, Set(items.map(\.id)).count == items.count else { return nil }
        self.items = items
    }

    public var bytes: UInt64 {
        items.reduce(0) { partial, item in
            let sum = partial.addingReportingOverflow(item.logicalBytes)
            return sum.overflow ? .max : sum.partialValue
        }
    }

    /// Unselected receipts may change; every selected receipt must still match.
    public func matches(currentItems: [StagedTrashItem]) -> Bool {
        items.allSatisfy { approved in
            let current = currentItems.filter { $0.id == approved.id }
            return current.count == 1 && current.first == approved
        }
    }

    public func approvedItems(currentItems: [StagedTrashItem]) -> [StagedTrashItem]? {
        matches(currentItems: currentItems) ? items : nil
    }

    public func checkedItems(_ ids: Set<String>) -> Self? {
        let checked = items.filter { ids.contains($0.id) }
        guard checked.count == ids.count else { return nil }
        return Self(items: checked)
    }
}

public struct PermanentDeleteResult: Sendable {
    public let deletedPaths: [String]
    public let missingPaths: [String]
    /// Total recorded sizes of confirmed deletions, not space freed. Nil if unrepresentable.
    public let logicalBytes: UInt64?
    public let freeBytesBefore: UInt64?
    public let freeBytesAfter: UInt64?
    public let failure: String?

    public var recoveredBytes: UInt64? {
        guard let freeBytesAfter, let freeBytesBefore else { return nil }
        return freeBytesAfter > freeBytesBefore ? freeBytesAfter - freeBytesBefore : 0
    }
}
