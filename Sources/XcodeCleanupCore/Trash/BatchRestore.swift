//  BatchRestore.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Foundation

/// Immutable receipt identities only. A plan itself does not prove that anything can be restored.
public struct BatchRestorePlan: Sendable {
    public let items: [StagedTrashItem]
    public let cleanupSessionID: String

    public init?(items: [StagedTrashItem]) {
        guard let session = items.first?.cleanupSessionID, Self.validIdentifier(session) else { return nil }
        var ids: Set<String> = [], leaves: Set<String> = [], ancestors: Set<String> = []
        var identities: Set<FileKey> = []
        for item in items {
            guard item.cleanupSessionID?.utf8.elementsEqual(session.utf8) == true,
                  Self.validIdentifier(item.candidateID), ids.insert(item.candidateID).inserted,
                  item.inode != 0, item.owner != nil, item.modifiedNanoseconds != nil,
                  identities.insert(FileKey(device: item.device, inode: item.inode)).inserted,
                  let destination = item.originalPath else { return nil }
            for path in [item.path, destination] {
                guard let claim = AuditPathClaim(path), claim.isCanonical,
                      !ancestors.contains(claim.key), !claim.parents.contains(where: leaves.contains),
                      leaves.insert(claim.key).inserted else { return nil }
                ancestors.formUnion(claim.parents)
            }
        }
        self.items = items
        self.cleanupSessionID = session
    }

    private struct FileKey: Hashable { let device: UInt64; let inode: UInt64 }
    private static func validIdentifier(_ id: String) -> Bool {
        !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && id.rangeOfCharacter(from: .controlCharacters) == nil
    }
}

/// Only successful exclusive renames appear here. No rollback or inference from later filesystem state.
public struct BatchRestoreResult: Sendable {
    public let restored: [TrashRestoreResult]
    public let failure: String?

    public init(restored: [TrashRestoreResult], failure: String?) {
        self.restored = restored
        self.failure = failure
    }
}
