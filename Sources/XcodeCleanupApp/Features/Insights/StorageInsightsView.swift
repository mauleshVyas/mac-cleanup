//
//  StorageInsightsView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import SwiftUI
import XcodeCleanupCore

struct StorageInsightsView: View {
    @Bindable var model: CleanupModel
    @State private var grouping: GrowthGrouping = .locations

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(AppStrings.whatGrew).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text(AppStrings.growthSubtitle).foregroundStyle(.secondary)
                    Text(AppStrings.historyPrivacy).font(.caption).foregroundStyle(.secondary)
                }
                if let message = model.historyMessage {
                    Label(message, systemImage: "exclamationmark.triangle").font(.callout)
                }
                if !model.projectWorkspaces.isEmpty {
                    WorkspaceGrowthSection(model: model)
                }
                ForEach(model.auditSession?.payload.measurementWarnings ?? [], id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle").font(.callout)
                }
                if let current = model.latestSnapshot, let comparison = model.growthComparison {
                    comparisonControls(current: current, comparison: comparison)
                    let rows = grouping.rows(in: comparison)
                    if rows.isEmpty {
                        Text(grouping.emptyMessage(current: current, comparison: comparison))
                    } else {
                        let scale = GrowthDeltaScale(rows: rows)
                        if scale.maximum > 0 {
                            Text(AppStrings.growthBarLegend).font(.caption).foregroundStyle(.secondary)
                        }
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { row in
                                GrowthLocationRow(row: row, deltaFraction: scale.fraction(for: row))
                                Divider()
                            }
                        }
                    }
                } else {
                    ContentUnavailableView(AppStrings.whatGrew, systemImage: "chart.bar.xaxis",
                                           description: Text(AppStrings.growthNoHistory))
                }
                Text(AppStrings.growthScope).font(.caption).foregroundStyle(.secondary)
            }
            .padding(24)
        }
    }

    @ViewBuilder
    private func comparisonControls(current: StorageSnapshot, comparison: StorageComparison) -> some View {
        if let baseline = model.comparisonBaseline {
            HStack {
                Picker(AppStrings.compareWith, selection: $model.growthBaselineID) {
                    ForEach(model.comparisonBaselines) { snapshot in
                        Text(AppStrings.historyDate(snapshot.date)).tag(Optional(snapshot.id))
                    }
                }
                .frame(maxWidth: 370)
                Picker(AppStrings.growthGrouping, selection: $grouping) {
                    Text(AppStrings.growthLocations).tag(GrowthGrouping.locations)
                    Text(AppStrings.growthProjects).tag(GrowthGrouping.projects)
                    Text(AppStrings.growthCategories).tag(GrowthGrouping.categories)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 360)
                Spacer(minLength: 0)
            }
            Text(AppStrings.growthDates(current: current.date, baseline: baseline.date)).font(.callout)
            Text(AppStrings.growthCoverage(matched: comparison.matchedCount, new: comparison.newCount,
                                          missing: comparison.unmeasuredCount))
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Label(AppStrings.growthFirstScan, systemImage: "clock")
        }
    }
}

enum GrowthGrouping {
    case locations, projects, categories

    func rows(in comparison: StorageComparison) -> [StorageChange] {
        switch self {
        case .locations: comparison.locations
        case .projects: comparison.projects
        case .categories: comparison.categories
        }
    }

    func emptyMessage(current: StorageSnapshot, comparison: StorageComparison) -> String {
        if current.measurements.isEmpty { return AppStrings.growthNoMeasurements }
        if self == .projects && comparison.matchedCount > 0 { return AppStrings.growthNoMatchedProjects }
        return AppStrings.growthNoMatches
    }
}

private struct GrowthLocationRow: View {
    let row: StorageChange
    let deltaFraction: Double?

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                Text(row.measurement.label).font(.headline).textSelection(.enabled)
                if let project = row.measurement.project {
                    Text(project).font(.caption).foregroundStyle(.secondary)
                }
                if !row.measurement.path.isEmpty {
                    Text(row.measurement.path).font(.caption).foregroundStyle(.secondary)
                        .textSelection(.enabled).lineLimit(2).help(row.measurement.path)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            sizeColumn(title: AppStrings.previousSize, value: row.previousBytes.map(StorageFormat.preciseBytes) ?? AppStrings.unknownSize)
            sizeColumn(title: AppStrings.currentSize, value: StorageFormat.preciseBytes(row.measurement.bytes))
            sizeColumn(title: AppStrings.sizeChange, value: AppStrings.sizeDelta(row), bar: deltaFraction)
        }
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }

    private func sizeColumn(title: String, value: String, bar: Double? = nil) -> some View {
        VStack(alignment: .trailing, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.monospacedDigit())
            if let bar { GrowthDeltaBar(fraction: bar) }
        }
        .frame(width: 115, alignment: .trailing)
    }
}

struct ScheduleStatusView: View {
    let model: CleanupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.scheduleStatusText).font(.callout)
            ScheduleDateRow(title: AppStrings.scheduleLastSuccess, value: AppStrings.date(model.schedule.lastSuccess))
            ScheduleDateRow(title: AppStrings.scheduleLastAttempt, value: AppStrings.date(model.schedule.lastAttempt))
            if model.preferences.scheduledChecksEnabled {
                if model.isSchedulePaused {
                    ScheduleDateRow(title: AppStrings.schedulePausedUntil, value: AppStrings.date(model.schedule.pausedUntil))
                }
                ScheduleDateRow(title: AppStrings.scheduleNextCheck,
                                value: model.isWorking ? AppStrings.scheduleAfterOperation : AppStrings.date(model.schedule.nextEligibleCheck))
                Button(model.isSchedulePaused ? AppStrings.scheduleResume : AppStrings.schedulePause,
                       action: model.toggleSchedulePause)
            }
            if let reason = model.schedule.failureReason {
                DisclosureGroup(AppStrings.scheduleFailureDetails) {
                    Text(reason).font(.caption).textSelection(.enabled)
                }
            }
        }
        .font(.caption)
    }
}

private struct ScheduleDateRow: View {
    let title: String
    let value: String

    var body: some View {
        LabeledContent(title, value: value)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(value)
    }
}
