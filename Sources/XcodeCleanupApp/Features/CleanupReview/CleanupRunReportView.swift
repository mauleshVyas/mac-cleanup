//
//  CleanupRunReportView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//
import SwiftUI
import XcodeCleanupCore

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
                if report.noMovesMessage == nil || !report.skipped.isEmpty || !report.unfinished.isEmpty || !report.absent.isEmpty {
                    Text(report.summary).font(.subheadline)
                }
                if let message = report.noMovesMessage { Text(message).font(.subheadline) }
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    measurements
                    if !report.problems.isEmpty {
                        Text(AppStrings.cleanupWarningsSection).font(.headline).accessibilityAddTraits(.isHeader)
                        Text(report.problems.joined(separator: "\n\n")).textSelection(.enabled)
                    }
                    rows(report.skipped, title: AppStrings.cleanupSkippedSection, offerWatches: true)
                    if !model.readyWatches.offers.isEmpty, report.skipped.contains(where: { model.readyWatches.offer(for: $0.id, report: report.id) != nil }) {
                        Text(AppStrings.watchDetail).font(.caption)
                        if !model.preferences.scheduledChecksEnabled || !model.preferences.notificationsEnabled || !model.notificationsAuthorized {
                            Text(AppStrings.watchPaused).font(.caption)
                        }
                        if model.readyWatches.isFull { Text(AppStrings.watchLimit).font(.caption) }
                    }
                    if !report.skipped.isEmpty { Text(AppStrings.cleanupSkippedNextSteps).foregroundStyle(.secondary) }
                    rows(report.unfinished, title: AppStrings.cleanupUnfinishedSection)
                    rows(report.absent, title: AppStrings.cleanupAbsentSection)
                    rows(report.moved, title: AppStrings.cleanupMovedSection)
                    rows(report.deleted, title: AppStrings.cleanupDeletedSection)
                    Text(model.isScanning ? AppStrings.cleanupRefreshing :
                         model.isDiscoveryCurrent ? AppStrings.cleanupRefreshed :
                         model.recheckMessage ?? AppStrings.cleanupRescanFirst).font(.callout)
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
                if model.canReviewUnfinished(report) {
                    Button(AppStrings.recoverSelection) { model.rescanForUnfinished(report) }
                        .disabled(model.isWorking)
                } else if !model.isWorking && !model.isDiscoveryCurrent {
                    Button(AppStrings.cleanupRescan) { model.rescanAfterCleanupReport() }
                }
                Button(AppStrings.cleanupDone) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 680)
        .onExitCommand { dismiss() }
    }

    private var measurements: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                if !report.moved.isEmpty {
                    metric(title: AppStrings.cleanupMovedSection, symbol: "trash",
                           value: report.movedBytesAtScan.map { AppStrings.receiptScanSize(StorageFormat.preciseBytes($0)) } ?? AppStrings.receiptUnmeasured,
                           detail: AppStrings.receiptTrashNote)
                    Divider()
                }
                metric(title: AppStrings.receiptFreeChange, symbol: "internaldrive",
                       value: AppStrings.freeSpaceChange(before: report.freeBefore, after: report.freeAfter),
                       detail: AppStrings.receiptReadings(before: report.freeBefore.map(StorageFormat.preciseBytes) ?? AppStrings.receiptUnmeasured,
                                                         after: report.freeAfter.map(StorageFormat.preciseBytes) ?? AppStrings.receiptUnmeasured))
                Text(AppStrings.receiptObserved).font(.caption).foregroundStyle(.secondary)
            }
            .padding(6)
        }
    }

    private func metric(title: String, symbol: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent {
                Text(value).monospacedDigit().fontWeight(.semibold).foregroundStyle(.primary)
            } label: {
                Label(title, systemImage: symbol)
            }
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func rows(_ rows: [CleanupRunReport.Row], title: String, offerWatches: Bool = false) -> some View {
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
                    if offerWatches, let offer = model.readyWatches.offer(for: row.id, report: report.id) {
                        let existing = model.readyWatches.existing(offer)
                        let action = existing == nil ? AppStrings.notifyWhenReady : AppStrings.stopWatching
                        Button(action) {
                            if let existing { model.readyWatches.remove(existing.id) }
                            else { model.readyWatches.add(row.id, report: report.id) }
                        }
                        .accessibilityLabel(AppStrings.watchAction(action, label: row.label))
                        .disabled(existing == nil && model.readyWatches.isFull)
                    }
                }
            }
        }
    }
}
