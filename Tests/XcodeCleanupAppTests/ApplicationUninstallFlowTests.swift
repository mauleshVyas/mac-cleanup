//  ApplicationUninstallFlowTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import Foundation
import Testing
@testable import XcodeCleanupApp
@testable import XcodeCleanupCore

@MainActor
struct ApplicationUninstallFlowTests {
    @Test func cancelAndPolicyChangesRevokeReviewAndSuccessfulMoveRefreshes() async throws {
        let model = try CleanupReportPreview.makeModel(mode: "uninstall")
        defer { CleanupReportPreview.clearPreferences() }
        await model.scanTask?.value
        let app = try #require(model.candidates.first)
        #expect(!app.isRecommended && !app.isActionable && model.selectableFilteredIDs.isEmpty)
        #expect(!model.candidates(for: .smartCleanup).contains(app))
        model.destination = .protected
        await model.reviewUninstall(app)
        #expect(model.presentedUninstall == nil)
        model.destination = .applications
        await model.reviewUninstall(app)
        let cancelled = try #require(model.presentedUninstall)
        model.presentedUninstall = nil
        await model.confirmUninstall(cancelled)
        #expect(model.uninstallMessage == nil && model.isDiscoveryCurrent)
        await model.reviewUninstall(app)
        let outdated = try #require(model.presentedUninstall)
        model.preferences.excludedPaths = [try #require(app.path)]
        #expect(model.presentedUninstall == nil && !model.isDiscoveryCurrent)
        await model.confirmUninstall(outdated)
        #expect(model.uninstallMessage == nil)
        model.preferences.excludedPaths = []
        model.scan()
        await model.scanTask?.value
        await model.reviewUninstall(app)
        let current = try #require(model.presentedUninstall)
        await model.confirmUninstall(outdated)
        #expect(model.presentedUninstall?.id == current.id && model.uninstallMessage == nil)
        await model.confirmUninstall(current)
        await model.scanTask?.value
        #expect(model.isDiscoveryCurrent && model.candidates.isEmpty && model.presentedUninstall == nil)
        #expect(model.uninstallMessage == AppStrings.uninstalled(app.label))
        #expect(model.stagedItems.isEmpty && model.presentedStagedReview == nil)
    }
}
