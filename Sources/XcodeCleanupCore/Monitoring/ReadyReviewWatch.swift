//  ReadyReviewWatch.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Foundation

/// Evidence for a one-item review, never an instruction to select, retry or move a file.
/// Only the caller can attest to the busy receipt, user opt-in and a later accepted full scan.
public struct ReadyReviewWatch: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public var candidateID: String { target.id }
    public var path: String { target.path }
    private let target: Target
    private let scope: Scope

    public init?(candidate: CleanupCandidate, audit: AuditPayload, discoveryScope: [String], now: Date = Date()) {
        guard now.timeIntervalSinceReferenceDate.isFinite, let target = Target(candidate),
              let scope = Scope(audit, arguments: discoveryScope),
              target.uniqueMatch(in: audit) != nil else { return nil }
        id = UUID()
        createdAt = now
        self.target = target
        self.scope = scope
    }

    /// A clock rollback must not extend the lifetime of previously saved evidence.
    public func isExpired(at now: Date) -> Bool {
        let age = now.timeIntervalSince(createdAt)
        return !(0..<(7 * 24 * 3600.0)).contains(age)
    }

    public func matchingCandidate(in audit: AuditPayload, discoveryScope: [String], now: Date = Date()) -> CleanupCandidate? {
        guard !isExpired(at: now), let current = Scope(audit, arguments: discoveryScope),
              scope.matches(current) else { return nil }
        return target.uniqueMatch(in: audit)
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        createdAt = try fields.decode(Date.self, forKey: .createdAt)
        target = try fields.decode(Target.self, forKey: .target)
        scope = try fields.decode(Scope.self, forKey: .scope)
        guard createdAt.timeIntervalSinceReferenceDate.isFinite, target.isValid, scope.isValid else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                     debugDescription: "Invalid ready-for-review watch evidence"))
        }
    }

    private struct Target: Codable, Equatable, Sendable {
        let id: String
        let path: String
        let category: String
        let bytes: UInt64
        let fingerprint: CandidateFingerprint

        init?(_ row: CleanupCandidate) {
            // Device/runtime commands carry different authority; they are not filesystem Trash items.
            guard row.isRecommended, row.identifier == nil, row.deviceSet == nil,
                  let fp = row.fingerprint, let path = row.path else { return nil }
            id = row.id; self.path = path; category = row.category; bytes = row.bytes; fingerprint = fp
            guard isValid else { return nil }
        }

        var isValid: Bool {
            validText(id) && validText(category) && AuditPathClaim(path)?.isCanonical == true
                && fingerprint.inode != 0 && fingerprint.owner != nil
        }

        func uniqueMatch(in audit: AuditPayload) -> CleanupCandidate? {
            guard let claim = AuditPathClaim(path),
                  audit.scanIssues?.contains(where: {
                      $0.candidateID == id || $0.path.flatMap(AuditPathClaim.init)?.key == claim.key
                  }) != true else { return nil }
            var match: CleanupCandidate?
            for row in audit.candidates {
                if row.id == id {
                    guard match == nil, let other = Target(row), id.utf8.elementsEqual(other.id.utf8),
                          path.utf8.elementsEqual(other.path.utf8), category.utf8.elementsEqual(other.category.utf8),
                          bytes == other.bytes, fingerprint == other.fingerprint else { return nil }
                    match = row
                } else {
                    // Even a protected row can invalidate a claim to the same file or an overlapping tree.
                    if let fp = row.fingerprint, fp.device == fingerprint.device, fp.inode == fingerprint.inode { return nil }
                    if let other = row.path.flatMap(AuditPathClaim.init),
                       claim.key == other.key || claim.parents.contains(other.key) || other.parents.contains(claim.key) { return nil }
                }
            }
            return match
        }
    }

    private struct Scope: Codable, Equatable, Sendable {
        let schema: Int
        let host: String
        let home: String
        let applications: String
        let arguments: [String]

        init?(_ audit: AuditPayload, arguments: [String]) {
            schema = audit.schemaVersion; host = audit.host; home = audit.home; applications = audit.applications
            self.arguments = arguments
            guard isValid else { return nil }
        }

        var isValid: Bool {
            schema == 2 && validText(host) && AuditPathClaim(home)?.isCanonical == true
                && AuditPathClaim(applications)?.isCanonical == true && !arguments.isEmpty
                && arguments.allSatisfy { !$0.isEmpty && !$0.utf8.contains(0) }
        }

        func matches(_ other: Scope) -> Bool {
            schema == other.schema && host.utf8.elementsEqual(other.host.utf8) && home.utf8.elementsEqual(other.home.utf8)
                && applications.utf8.elementsEqual(other.applications.utf8)
                && arguments.elementsEqual(other.arguments) { $0.utf8.elementsEqual($1.utf8) }
        }
    }

    private static func validText(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.rangeOfCharacter(from: .controlCharacters) == nil
    }
}
