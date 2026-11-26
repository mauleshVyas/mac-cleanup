//
//  VolumeCapacity.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.
//

import Foundation

/// A missing reading is unknown; zero is a valid measurement on a full disk.
public enum VolumeCapacity {
    /// A valid pair can report an empty or a full volume; missing or contradictory readings cannot.
    public static func usedBytes(free: UInt64?, total: UInt64?) -> UInt64? {
        guard let free, let total, total > 0, free <= total else { return nil }
        return total - free
    }

    public static func read(at volumeURL: URL = FileManager.default.homeDirectoryForCurrentUser)
        -> (free: UInt64?, total: UInt64?) {
        let attributes = try? FileManager.default.attributesOfFileSystem(forPath: volumeURL.path)
        return ((attributes?[.systemFreeSize] as? NSNumber)?.uint64Value,
                (attributes?[.systemSize] as? NSNumber)?.uint64Value)
    }
}
