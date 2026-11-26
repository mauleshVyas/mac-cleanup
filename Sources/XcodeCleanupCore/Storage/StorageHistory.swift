//
//  StorageHistory.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import Foundation

public struct TestProductWorkspace: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let provider: String
    public let name: String
    public let path: String
    public let bytes: UInt64?
    public let keepLatest: Int
    public let minimumAgeHours: Int
    public let maximumBytes: UInt64?
    public let eligibleBytes: UInt64
    public let remainingBytes: UInt64?

    enum CodingKeys: String, CodingKey {
        case id, provider, name, path, bytes
        case keepLatest = "keep_latest", minimumAgeHours = "minimum_age_hours"
        case maximumBytes = "maximum_bytes", eligibleBytes = "eligible_bytes", remainingBytes = "remaining_bytes"
    }
}

public struct StorageMeasurement: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let category: String
    public let project: String?
    public let path: String
    public let bytes: UInt64

    public init(id: String, label: String, category: String, project: String? = nil, path: String, bytes: UInt64) {
        self.id = id
        self.label = label
        self.category = category
        self.project = project
        self.path = path
        self.bytes = bytes
    }
}

public struct StorageSnapshot: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let date: Date
    public let scope: String
    public let measurements: [StorageMeasurement]
    /// First measured scan after a confirmed move from this workspace; not the size at deletion time.
    public let postCleanupWorkspacePaths: Set<String>?

    public init(id: String, date: Date, scope: String, measurements: [StorageMeasurement],
                postCleanupWorkspacePaths: Set<String>? = nil) {
        self.id = id
        self.date = date
        self.scope = scope
        // One ancestor measurement wins over any nested entry. Never add the
        // same path twice, even if a candidate changes category or identity.
        var kept: [StorageMeasurement] = []
        var identifiers: Set<String> = []
        let idCounts = Dictionary(measurements.map { ($0.id, 1) }, uniquingKeysWith: +)
        let pathCounts = Dictionary(measurements.map { ($0.path, 1) }, uniquingKeysWith: +)
        for item in measurements.sorted(by: { ($0.path.count, $0.path, $0.id) < ($1.path.count, $1.path, $1.id) }) {
            if item.path.hasSuffix("/test-products"), idCounts[item.id] != 1 || pathCounts[item.path] != 1 { continue }
            guard item.path.hasPrefix("/"), !identifiers.contains(item.id),
                  !kept.contains(where: { $0.path == item.path || item.path.hasPrefix($0.path == "/" ? "/" : $0.path + "/") }) else { continue }
            kept.append(item)
            identifiers.insert(item.id)
            if kept.count == 2_000 { break }
        }
        self.measurements = kept.sorted { $0.id < $1.id }
        self.postCleanupWorkspacePaths = postCleanupWorkspacePaths.map { $0.intersection(kept.map(\.path)) }
    }
}

public struct StorageChange: Identifiable, Equatable, Sendable {
    public let measurement: StorageMeasurement
    public let previousBytes: UInt64?
    public var id: String { measurement.id }
    public var magnitude: UInt64 {
        guard let previousBytes else { return 0 }
        return measurement.bytes >= previousBytes ? measurement.bytes - previousBytes : previousBytes - measurement.bytes
    }
    public var increased: Bool { previousBytes.map { measurement.bytes > $0 } ?? false }
    public var decreased: Bool { previousBytes.map { measurement.bytes < $0 } ?? false }
}

public struct StorageComparison: Sendable {
    public let locations: [StorageChange]
    public let categories: [StorageChange]
    public let projects: [StorageChange]
    public let unmeasuredCount: Int
    public let newCount: Int
    public let matchedCount: Int

    public init(current: StorageSnapshot, baseline: StorageSnapshot?) {
        let baseline = baseline?.scope == current.scope ? baseline : nil
        let before = Dictionary(baseline?.measurements.map { ($0.id, $0) } ?? [], uniquingKeysWith: { first, _ in first })
        var matchedIDs: Set<String> = []
        let changes = current.measurements.map { item -> StorageChange in
            let previous = before[item.id]
            let matches = previous?.path == item.path && previous?.category == item.category
            if matches { matchedIDs.insert(item.id) }
            return StorageChange(measurement: item, previousBytes: matches ? previous?.bytes : nil)
        }
        locations = changes.sorted(by: Self.ordered)
        matchedCount = matchedIDs.count
        newCount = changes.count - matchedCount
        unmeasuredCount = before.count - matchedCount
        // Category changes contain matched paths only; no absent reading is zero.
        let groups = Dictionary(grouping: changes.filter { $0.previousBytes != nil }, by: { $0.measurement.category })
        categories = groups.map { category, items in
            StorageChange(measurement: StorageMeasurement(
                id: category, label: category, category: category, path: "",
                bytes: items.reduce(0) { Self.sum($0, $1.measurement.bytes) }
            ), previousBytes: items.reduce(0) { Self.sum($0, $1.previousBytes ?? 0) })
        }.sorted(by: Self.ordered)
        let projectGroups = Dictionary(grouping: changes.filter { $0.previousBytes != nil && $0.measurement.project != nil },
                                       by: { $0.measurement.project ?? "" })
        projects = projectGroups.map { project, items in
            StorageChange(measurement: StorageMeasurement(
                id: project, label: project, category: "", project: nil, path: "",
                bytes: items.reduce(0) { Self.sum($0, $1.measurement.bytes) }
            ), previousBytes: items.reduce(0) { Self.sum($0, $1.previousBytes ?? 0) })
        }.sorted(by: Self.ordered)
    }

    private static func sum(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
        let value = lhs.addingReportingOverflow(rhs)
        return value.overflow ? .max : value.partialValue
    }

    private static func ordered(_ lhs: StorageChange, _ rhs: StorageChange) -> Bool {
        if lhs.increased != rhs.increased { return lhs.increased }
        if lhs.magnitude != rhs.magnitude { return lhs.magnitude > rhs.magnitude }
        if lhs.measurement.bytes != rhs.measurement.bytes { return lhs.measurement.bytes > rhs.measurement.bytes }
        return lhs.id < rhs.id
    }
}

public struct StorageHistory: Codable, Equatable, Sendable {
    public private(set) var snapshots: [StorageSnapshot] = []
    public init() {}

    public mutating func record(_ snapshot: StorageSnapshot) {
        snapshots.removeAll { $0.id == snapshot.id }
        snapshots.append(snapshot)
        snapshots.sort { ($0.date, $0.id) < ($1.date, $1.id) }
        snapshots = Array(snapshots.suffix(60))
    }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Xcode Cleanup/storage-history.json")
    }

    public static func load(from url: URL = defaultURL) throws -> Self {
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard ((attributes[.size] as? NSNumber)?.intValue ?? .max) <= 16_000_000 else { throw CocoaError(.fileReadTooLarge) }
        let data = try Data(contentsOf: url)
        let decoded = try JSONDecoder().decode(Self.self, from: data)
        var bounded = Self()
        for item in decoded.snapshots.suffix(60) {
            bounded.record(StorageSnapshot(id: item.id, date: item.date, scope: item.scope, measurements: item.measurements))
        }
        return bounded
    }

    public func save(to url: URL = defaultURL) throws {
        let data = try JSONEncoder().encode(self)
        guard data.count <= 16_000_000 else { throw CocoaError(.fileWriteOutOfSpace) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
