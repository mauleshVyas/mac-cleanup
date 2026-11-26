//  RetryReviewContext.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Foundation
import XcodeCleanupCore

/// Binds a read-only recovery suggestion to its receipt, source and discovery rules.
struct RetryReviewContext {
    let reportID: UUID
    let previousAudit: URL
    let home: String
    let host: String
    let policy: CleanupPreferences
    let previousCount: Int
    let projectID: String?
    let draft: CleanupRetrySelection
}
