//  StorageFormat.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import Foundation

public enum StorageFormat {
    private static let formatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB]
        formatter.countStyle = .binary
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter
    }()

    public static func bytes(_ value: UInt64) -> String {
        formatter.string(fromByteCount: Int64(clamping: value))
    }

    /// Preserve nonzero changes below a megabyte without changing existing size labels.
    public static func preciseBytes(_ value: UInt64) -> String {
        guard value < 1_048_576 else { return bytes(value) }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB]
        formatter.countStyle = .binary
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: Int64(value))
    }
}
