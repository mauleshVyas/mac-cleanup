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
        #expect(model.uninstallReceipt == nil && model.isDiscoveryCurrent)
        await model.reviewUninstall(app)
        let outdated = try #require(model.presentedUninstall)
        model.preferences.excludedPaths = [try #require(app.path)]
        #expect(model.presentedUninstall == nil && !model.isDiscoveryCurrent)
        await model.confirmUninstall(outdated)
        #expect(model.uninstallReceipt == nil)
        model.preferences.excludedPaths = []
        model.scan()
        await model.scanTask?.value
        await model.reviewUninstall(app)
        let current = try #require(model.presentedUninstall)
        await model.confirmUninstall(outdated)
        #expect(model.presentedUninstall?.id == current.id && model.uninstallReceipt == nil)
        await model.confirmUninstall(current)
        await model.scanTask?.value
        #expect(model.isDiscoveryCurrent && model.candidates.isEmpty && model.presentedUninstall == nil)
        #expect(model.uninstallReceipt?.summary == AppStrings.uninstalled(app.label))
        #expect(model.stagedItems.isEmpty && model.presentedStagedReview == nil)
    }

    @Test func reportsOnlyChosenLeftoversAndRefusesUnknownOrExcludedPaths() async throws {
        let instance = UUID()
        let model = try CleanupReportPreview.makeModel(mode: "uninstall", instance: instance)
        defer { CleanupReportPreview.clearPreferences(instance: instance) }
        await model.scanTask?.value
        let app = try #require(model.candidates.first)
        let prefs = "/fixture/Library/Preferences/org.example.notebook.plist"
        model.preferences.excludedPaths = [prefs]
        model.scan()
        await model.scanTask?.value
        await model.reviewUninstall(app)
        let original = try #require(model.presentedUninstall)
        let items = original.bundle.leftovers
        #expect(items.count == 2 && !items.contains { $0.path == prefs })
        await model.confirmUninstall(original, selectedLeftoverIDs: [prefs])
        #expect(model.isShowingError && model.uninstallReceipt == nil && model.candidates.contains(app))
        model.isShowingError = false
        model.errorMessage = nil
        await model.reviewUninstall(app)
        let fresh = try #require(model.presentedUninstall)
        let cache = try #require(items.first { $0.kind == .cache })
        let support = try #require(items.first { $0.kind == .support })
        await model.confirmUninstall(fresh, selectedLeftoverIDs: [cache.id, support.id])
        await model.scanTask?.value
        let receipt = try #require(model.uninstallReceipt)
        #expect(receipt.outcome.movedLeftoverPaths == [cache.path] && receipt.outcome.keptLeftoverPaths == [support.path])
        #expect(receipt.summary == AppStrings.uninstallSummary(app.label, moved: 1, selected: 2))
        #expect(model.candidates.isEmpty && model.isDiscoveryCurrent && !model.isShowingError)
    }
}
