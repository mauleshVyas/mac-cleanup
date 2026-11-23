//
//  CleanupRunReportView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//
import SwiftUI

struct CleanupRunReportView: View {
    let report: CleanupRunReport
    let model: CleanupModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                #if DEBUG
                if ProcessInfo.processInfo.environment["MAC_CLEANUP_QA_RESULT"] != nil {
                    Text(AppStrings.cleanupPreviewLabel).font(.caption)
                }
                #endif
                Text(report.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(report.summary).font(.subheadline)
                if let message = report.noMovesMessage { Text(message) }
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !report.problems.isEmpty {
                        Text(AppStrings.cleanupWarningsSection).font(.headline).accessibilityAddTraits(.isHeader)
                        Text(report.problems.joined(separator: "\n\n")).textSelection(.enabled)
                    }
                    rows(report.skipped, title: AppStrings.cleanupSkippedSection)
                    if !report.skipped.isEmpty { Text(AppStrings.cleanupSkippedNextSteps).foregroundStyle(.secondary) }
                    rows(report.unfinished, title: AppStrings.cleanupUnfinishedSection)
                    rows(report.moved, title: AppStrings.cleanupMovedSection)
                    rows(report.deleted, title: AppStrings.cleanupDeletedSection)
                    if !report.moved.isEmpty { Text(AppStrings.reviewTrashMessage).foregroundStyle(.secondary) }
                    Text(AppStrings.cleanupRescanFirst).font(.callout)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .frame(height: 340)
            Divider()
            HStack {
                if !report.moved.isEmpty {
                    Button(AppStrings.cleanupShowTrash) {
                        model.destination = .staged
                        dismiss()
                    }
                }
                Spacer()
                Button(AppStrings.cleanupRescan) { model.rescanAfterCleanupReport() }
                Button(AppStrings.cleanupDone) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 680)
        .onExitCommand { dismiss() }
    }

    @ViewBuilder private func rows(_ rows: [CleanupRunReport.Row], title: String) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.label).font(.body.weight(.semibold))
                        if let path = row.path { Text(path).font(.caption).textSelection(.enabled) }
                        if let detail = row.detail { Text(detail).foregroundStyle(.secondary) }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
