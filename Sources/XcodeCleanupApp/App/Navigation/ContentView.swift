//  ContentView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import SwiftUI
import XcodeCleanupCore

struct ContentView: View {
    let model: CleanupModel

    var body: some View {
        @Bindable var model = model

        NavigationSplitView {
            Sidebar(model: model, destination: $model.destination)
                .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 260)
        } detail: {
            searchableDetail(searchText: $model.searchText)
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        if model.savedPreferencesUnreadable {
                            HStack {
                                Label(AppStrings.preferencesPaused, systemImage: "exclamationmark.triangle")
                                Spacer()
                                SettingsLink { Text(AppStrings.settings) }
                            }
                            .padding()
                        }
                        if model.stagedHistoryError != nil {
                            HStack {
                                Label(AppStrings.stagedHistoryPaused, systemImage: "exclamationmark.triangle")
                                Spacer()
                                if model.destination != .staged {
                                    Button(AppStrings.staged) { model.destination = .staged }
                                }
                                Button(AppStrings.retryTrashHistory, action: model.reloadStagedHistory)
                                    .disabled(model.isWorking || model.isPresentingPrompt)
                            }
                            .padding()
                        }
                        ScanControlView(model: model)
                        if model.destination == .overview, let notice = model.criticalReviewNotice {
                            HStack {
                                Label(notice, systemImage: "internaldrive")
                                Spacer()
                                Button(AppStrings.okay) { model.criticalReviewNotice = nil }
                            }.font(.callout).padding(.horizontal).padding(.vertical, 6)
                        }
                        if model.destination == .applications, let receipt = model.uninstallReceipt {
                            ApplicationUninstallReceiptView(receipt: receipt)
                        }
                    }
                }
                .navigationTitle(model.destination.title)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if ![.staged, .journal, .projectBundles, .systemData, .applications].contains(model.destination) { CandidateSelectionBar(model: model) }
                }
                .toolbar { toolbar }
        }
        .frame(minWidth: 1_040, minHeight: 720)
        .sheet(item: $model.presentedUninstall) { request in
            ApplicationUninstallSheet(request: request, model: model).id(request.id)
        }
        .sheet(item: $model.presentedReview) { review in
            CleanupReviewSheet(review: review, model: model).id(review.id)
        }
        .sheet(item: $model.presentedStagedReview) { review in
            StagedDeletionReviewSheet(model: model, review: review).id(review.id)
        }
        .sheet(item: $model.restoringItem) { item in
            RestoreReviewSheet(model: model, item: item)
        }
        .sheet(item: $model.batchReview) { review in
            SessionRestoreReviewSheet(model: model, review: review)
        }
        .sheet(item: $model.presentedCleanupReport) { report in
            CleanupRunReportView(report: report, model: model)
        }
        .alert(AppStrings.cleanupError, isPresented: $model.isShowingError) {
            Button(AppStrings.okay) {
                model.errorMessage = nil
            }
        } message: {
            Text(model.errorMessage ?? AppStrings.unknownError)
        }
        .task {
            if model.auditSession == nil {
                model.scan()
            }
        }
        .onChange(of: model.destination) {
            model.searchText = ""
            model.filter = .all
        }
        .onChange(of: model.isWorking || model.isPresentingPrompt, initial: true) {
            model.resumeCleanupRefresh()
            model.resumeCriticalSpaceAlert()
            model.resumeReadyReview()
            model.resumeBudgetAlert()
        }
    }

    @ViewBuilder
    private func searchableDetail(searchText: Binding<String>) -> some View {
        if model.auditSession != nil && ![.overview, .staged, .journal, .growth, .guidance, .projectBundles].contains(model.destination) {
            detail.searchable(text: searchText, placement: .toolbar, prompt: AppStrings.searchCandidates)
        } else {
            detail
        }
    }

    @ViewBuilder
    private var detail: some View {
        if model.destination == .staged, let error = model.stagedHistoryError {
            ContentUnavailableView {
                Label(AppStrings.stagedHistoryUnavailable, systemImage: "exclamationmark.triangle")
            } description: { Text(error).textSelection(.enabled) }
            actions: { Button(AppStrings.openTrash, action: model.openTrash) }
        } else if model.destination == .journal {
            CleanupHistoryView(model: model)
        } else if model.destination == .staged {
            StagedItemsView(model: model)
        } else if model.destination == .projectBundles, let id = model.budgetWorkspaceID {
            ProjectBundleReviewView(model: model, workspaceID: id)
                .id(id)
        } else if model.auditSession == nil && model.isWorking {
            Spacer()
        } else if model.auditSession == nil {
            EmptyScanView(scan: model.scan)
        } else {
            switch model.destination {
            case .overview:
                OverviewView(model: model, reviewCleanup: model.presentSelectedReview)
            case .growth:
                StorageInsightsView(model: model)
            case .systemData:
                if let breakdown = model.systemData {
                    SystemDataView(breakdown: breakdown, warnings: model.auditSession?.payload.measurementWarnings ?? [],
                                   query: model.searchText, reveal: model.revealMeasurement, openSettings: model.openStorageSettings)
                }
            case .guidance:
                ScanGuidanceView(model: model)
            default:
                CandidateBrowser(model: model)
                    .id(model.destination)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                model.scan()
            } label: {
                Label(
                    model.auditSession == nil ? AppStrings.scanNow : AppStrings.rescan,
                    systemImage: "arrow.clockwise"
                )
            }
            .disabled(model.isWorking)
        }
    }

}
