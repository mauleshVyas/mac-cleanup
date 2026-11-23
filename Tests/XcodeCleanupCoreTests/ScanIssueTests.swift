//
//  ScanIssueTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//
import Foundation
import Testing
@testable import XcodeCleanupCore

struct ScanIssueTests {
    @Test func busyPathCanOnlyUseExactReadOnlyRecheck() throws {
        let issue = try JSONDecoder().decode(ScanIssue.self, from: Data(#"{"id":"x","kind":"open-path","group":"paths","source":"fixture","path":"/private/tmp/fixture","detail":"fixture"}"#.utf8))
        #expect(issue.canRecheck)
        #expect(!issue.canShowAccessSettings)
        #expect(!issue.canShowRules)
    }
    @Test func unknownGuidanceCannotChooseAnEngineAction() throws {
        let issue = try JSONDecoder().decode(ScanIssue.self, from: Data("""
            {"id":"x","kind":"delete","group":"apply","source":"fixture","detail":"fixture"}
            """.utf8))
        #expect(!issue.canRecheck)
        #expect(!issue.canShowRules)
        #expect(!issue.canShowAccessSettings)
    }
    @Test func scopedResultCannotDecodeAsAnAuthoritativeAudit() {
        let data = Data(#"{"recheck":true,"group":"caches","scan_issues":[]}"#.utf8)
        #expect(throws: DecodingError.self) { _ = try JSONDecoder().decode(AuditPayload.self, from: data) }
    }
}
