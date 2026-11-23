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
                .safeAreaInset(edge: .top, spacing: 0) { ScanControlView(model: model) }
                .navigationTitle(model.destination.title)
                .toolbar { toolbar }
        }
        .frame(minWidth: 1_040, minHeight: 720)
        .sheet(item: $model.presentedReview) { review in
            CleanupReviewSheet(review: review, model: model)
        }
        .sheet(item: $model.presentedStagedReview) { review in
            StagedDeletionReviewSheet(model: model, review: review)
        }
        .sheet(item: $model.restoringItem) { item in
            RestoreReviewSheet(model: model, item: item)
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
    }

    @ViewBuilder
    private func searchableDetail(searchText: Binding<String>) -> some View {
        if model.auditSession != nil && model.destination != .overview && model.destination != .staged && model.destination != .growth && model.destination != .guidance {
            detail.searchable(text: searchText, placement: .toolbar, prompt: AppStrings.searchCandidates)
        } else {
            detail
        }
    }

    @ViewBuilder
    private var detail: some View {
        if model.auditSession == nil && model.isWorking {
            Spacer()
        } else if model.auditSession == nil {
            EmptyScanView(scan: model.scan)
        } else {
            switch model.destination {
            case .overview:
                OverviewView(model: model, reviewCleanup: model.presentSelectedReview)
            case .growth:
                StorageInsightsView(model: model)
            case .guidance:
                ScanGuidanceView(model: model)
            case .staged:
                StagedItemsView(model: model)
            default:
                CandidateBrowser(model: model)
                    .id(model.destination)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if !model.selectedCandidates.isEmpty {
                Button(action: model.presentSelectedReview) {
                    Label(AppStrings.reviewCleanup, systemImage: "checklist")
                }
                .buttonStyle(.borderedProminent)
                .help(AppStrings.reviewSelectionHelp(model.selectedCandidates.count))
                .disabled(model.isWorking || !model.isDiscoveryCurrent)
            }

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
