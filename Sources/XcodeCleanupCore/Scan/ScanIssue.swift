//
//  ScanIssue.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import Foundation

/// Diagnostic metadata is deliberately separate from cleanup candidates/authority.
public struct ScanIssue: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: String
    public let group: String
    public let source: String
    public let path: String?
    public let detail: String
    public let candidateID: String?
    public let workspaceID: String?

    public var canRecheck: Bool {
        ["caches", "logs", "bundles", "codex", "activity"].contains(group)
            || (["access", "paths"].contains(group) && path?.hasPrefix("/") == true)
    }
    public var canShowRules: Bool { ["retained", "recent", "excluded"].contains(kind) && workspaceID != nil }
    public var canShowAccessSettings: Bool { kind == "measurement" }

    enum CodingKeys: String, CodingKey {
        case id, kind, group, source, path, detail
        case candidateID = "candidate_id"
        case workspaceID = "workspace_id"
    }
}

public struct ScanRecheck: Decodable, Sendable {
    public let recheck: Bool
    public let group: String
    public let issues: [ScanIssue]
    enum CodingKeys: String, CodingKey { case recheck, group; case issues = "scan_issues" }
}
