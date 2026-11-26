//  AuditModels.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import Foundation

public enum CandidateRisk: String, Codable, CaseIterable, Sendable {
    case regenerable
    case destructive
    case preserve

    public var displayName: String {
        switch self {
        case .regenerable: "Safe to Rebuild"
        case .destructive: "Review First"
        case .preserve: "Protected"
        }
    }
}

public enum CleanupArea: String, CaseIterable, Identifiable, Sendable {
    case developer
    case caches
    case logs
    case largeFiles
    case applications
    case systemData

    public var id: String { rawValue }
}

public enum CandidateSort: String, CaseIterable, Identifiable, Sendable {
    case size = "Largest First"
    case name = "Name"
    case risk = "Safety"

    public var id: String { rawValue }
}

public struct CandidateFingerprint: Codable, Hashable, Sendable {
    public let device: UInt64
    public let inode: UInt64
    public let owner: UInt32?
    public let modifiedNanoseconds: UInt64
    public let bytes: UInt64

    enum CodingKeys: String, CodingKey {
        case device
        case inode
        case owner = "uid"
        case modifiedNanoseconds = "modified_ns"
        case bytes
    }
}

public struct CleanupCandidate: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let category: String
    public let label: String
    public let path: String?
    public let bytes: UInt64
    public let risk: CandidateRisk
    public let action: String
    public let reason: String
    public let evidence: [String]
    public let regenerationCost: String
    public let identifier: String?
    public let deviceSet: String?
    public let fingerprint: CandidateFingerprint?

    public var isActionable: Bool {
        risk != .preserve && ["trash-path", "simctl-delete-device", "simctl-runtime-delete"].contains(action)
    }
    public var isIrreversible: Bool { action.hasPrefix("simctl-") }
    public var isRecommended: Bool {
        risk == .regenerable && action == "trash-path" && fingerprint != nil && path?.isEmpty == false
    }

    public var area: CleanupArea {
        let lowerCategory = category.lowercased()
        if id.hasPrefix("large-file:") { return .largeFiles }
        if id.hasPrefix("installed-app:") { return .applications }
        if id.hasPrefix("app-support:")
            || id.hasPrefix("personal:")
            || id.hasPrefix("user-trash:") {
            return .systemData
        }
        if id.hasPrefix("user-log:") || lowerCategory.contains("log") {
            return .logs
        }
        if id.hasPrefix("cache:")
            || lowerCategory.contains("cache")
            || lowerCategory.contains("installer") {
            return .caches
        }
        return .developer
    }

    enum CodingKeys: String, CodingKey {
        case id
        case category
        case label
        case path
        case bytes
        case risk
        case action
        case reason
        case evidence
        case regenerationCost = "regeneration_cost"
        case identifier
        case deviceSet = "device_set"
        case fingerprint
    }
}

public struct AuditPayload: Codable, Sendable {
    public let schemaVersion: Int
    public let createdAt: String
    public let host: String
    public let home: String
    public let applications: String
    public let candidateBytes: UInt64
    public let actionableBytes: UInt64
    public let bytesByRisk: [String: UInt64]
    public let candidates: [CleanupCandidate]
    public let storageMeasurements: [StorageMeasurement]?
    /// Inspection-only sizes; not growth history or a source of cleanup candidates.
    public var inspectionMeasurements: [StorageMeasurement]? = nil
    public let testProductWorkspaces: [TestProductWorkspace]?
    /// Diagnostic bundle names and reasons; never a source of cleanup targets.
    public let keptTestBundles: [String: [String: String]]?
    public let measurementWarnings: [String]?
    public let scanIssues: [ScanIssue]?

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case createdAt = "created_at"
        case host
        case home
        case applications
        case candidateBytes = "candidate_bytes"
        case actionableBytes = "actionable_bytes"
        case bytesByRisk = "bytes_by_risk"
        case candidates
        case storageMeasurements = "storage_measurements"
        case inspectionMeasurements = "inspection_measurements"
        case testProductWorkspaces = "test_product_workspaces"
        case keptTestBundles = "kept_test_bundles"
        case measurementWarnings = "measurement_warnings"
        case scanIssues = "scan_issues"
    }
}

public struct AuditSession: Sendable {
    public let payload: AuditPayload
    public let directoryURL: URL
    public let auditURL: URL
    public let reportURL: URL
    public let freeBytes: UInt64?
    public let totalBytes: UInt64?
}
