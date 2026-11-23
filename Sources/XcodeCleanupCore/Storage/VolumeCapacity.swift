//
//  VolumeCapacity.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.
//

import Foundation

/// A missing reading is unknown; zero is a valid measurement on a full disk.
public enum VolumeCapacity {
    public static func read(at volumeURL: URL = FileManager.default.homeDirectoryForCurrentUser)
        -> (free: UInt64?, total: UInt64?) {
        let attributes = try? FileManager.default.attributesOfFileSystem(forPath: volumeURL.path)
        return ((attributes?[.systemFreeSize] as? NSNumber)?.uint64Value,
                (attributes?[.systemSize] as? NSNumber)?.uint64Value)
    }
}
