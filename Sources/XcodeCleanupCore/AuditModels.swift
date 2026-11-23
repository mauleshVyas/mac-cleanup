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
    public let testProductWorkspaces: [TestProductWorkspace]?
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
        case testProductWorkspaces = "test_product_workspaces"
        case measurementWarnings = "measurement_warnings"
        case scanIssues = "scan_issues"
    }
}

public struct AuditSession: Sendable {
    public let payload: AuditPayload
    public let directoryURL: URL
    public let auditURL: URL
    public let reportURL: URL
    public let freeBytes: UInt64
    public let totalBytes: UInt64
}

public struct AppliedItem: Codable, Sendable {
    public let id: String
    public let result: String
    public let path: String?
}

public struct SkippedCleanupItem: Codable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let path: String?
    public let reason: String
}

public struct ApplyResult: Codable, Sendable {
    public let appliedAt: String
    public let results: [AppliedItem]
    public let freeBytesBefore: UInt64
    public let freeBytesAfter: UInt64
    public let immediateReclaimedBytes: UInt64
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
}

public struct ApplyOutcome: Sendable {
    public let result: ApplyResult
    public let stagedItems: [StagedTrashItem]
    public let trackingWarning: String?
}

public struct PermanentDeleteResult: Sendable {
    public let deletedPaths: [String]
    public let missingPaths: [String]
    public let logicalBytes: UInt64
    public let freeBytesBefore: UInt64
    public let freeBytesAfter: UInt64
    public let failure: String?

    public var recoveredBytes: UInt64 {
        freeBytesAfter > freeBytesBefore ? freeBytesAfter - freeBytesBefore : 0
    }
}

public enum CleanupFilter: String, CaseIterable, Identifiable {
    case actionable = "Ready to Clean"
    case recommended = "Safe"
    case all = "All"
    case preserve = "Protected"

    public var id: String { rawValue }
}

public enum CleanupSelection {
    public static func actionableIDs(in candidates: [CleanupCandidate]) -> Set<String> {
        Set(candidates.lazy.filter(\.isActionable).map(\.id))
    }
}

/// The exact audit and selection displayed before a cleanup can be authorized.
public struct CleanupReview: Identifiable, Sendable {
    public let id = UUID()
    public let auditURL: URL
    public let candidates: [CleanupCandidate]
    public let isRecommendedOnly: Bool

    public init?(auditURL: URL, candidates: [CleanupCandidate]) {
        self.init(auditURL: auditURL, candidates: candidates, isRecommendedOnly: false)
    }

    /// Build a recoverable-only review independently of any manual selections.
    public static func recommended(auditURL: URL, candidates: [CleanupCandidate]) -> Self? {
        Self(auditURL: auditURL, candidates: candidates.filter(\.isRecommended), isRecommendedOnly: true)
    }

    private init?(auditURL: URL, candidates: [CleanupCandidate], isRecommendedOnly: Bool) {
        guard !candidates.isEmpty, candidates.allSatisfy(\.isActionable) else { return nil }
        self.auditURL = auditURL
        self.candidates = candidates
        self.isRecommendedOnly = isRecommendedOnly
    }

    public var trashCandidates: [CleanupCandidate] { candidates.filter { !$0.isIrreversible } }
    public var irreversibleCandidates: [CleanupCandidate] { candidates.filter(\.isIrreversible) }
    public var bytes: UInt64 { candidates.reduce(0) { $0 + $1.bytes } }

    public func matches(auditURL: URL?, candidates: [CleanupCandidate]) -> Bool {
        self.auditURL == auditURL && self.candidates == candidates
    }

    public func approvedIDs(
        auditURL: URL?,
        candidates: [CleanupCandidate],
        allowIrreversible: Bool
    ) -> [String]? {
        guard matches(auditURL: auditURL, candidates: candidates),
              !isRecommendedOnly || !allowIrreversible,
              allowIrreversible || irreversibleCandidates.isEmpty else { return nil }
        return self.candidates.map(\.id)
    }
}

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
