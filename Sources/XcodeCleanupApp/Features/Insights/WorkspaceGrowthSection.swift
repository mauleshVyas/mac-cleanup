//  WorkspaceGrowthSection.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import SwiftUI
import XcodeCleanupCore

struct WorkspaceGrowthSection: View {
    @Bindable var model: CleanupModel
    @State private var chosenID: String?

    var body: some View {
        let spaces = model.projectWorkspaces
        if let workspace = spaces.first(where: { $0.id == chosenID }) ?? spaces.first, let payload = model.auditSession?.payload {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Picker(AppStrings.growthWorkspace, selection: Binding(get: { workspace.id }, set: { chosenID = $0 })) {
                        ForEach(spaces) { space in
                            Text(AppStrings.workspaceChoice(space.name, space.provider)).tag(space.id)
                        }
                    }
                    if let timeline = WorkspaceGrowthTimeline(workspace: workspace, history: model.history,
                                                           scope: payload.host + "|" + payload.home, home: payload.home) {
                        WorkspaceReadingList(timeline: timeline)
                    }
                    HStack {
                        Button(AppStrings.reviewTestBundles) { model.reviewGrowthWorkspace(workspace) }
                            .disabled(!model.canStartQuickCleanup || !model.isDiscoveryCurrent ||
                                (workspace.maximumBytes == nil && model.scopedTestBundles(workspace.id).isEmpty))
                        Button(AppStrings.growthEditRetention) {
                            model.editingGrowthProject = ProjectPolicyDraft(id: workspace.id, name: workspace.name,
                                                                         policy: model.preferences.policy(for: workspace.id))
                        }
                        .disabled(!model.canStartQuickCleanup || !model.isDiscoveryCurrent)
                    }
                }
                .padding(6).frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Label(AppStrings.workspaceGrowth, systemImage: "chart.bar.xaxis").accessibilityAddTraits(.isHeader)
            }
            .sheet(item: $model.editingGrowthProject) { draft in
                ProjectPolicyEditor(draft: draft) { model.saveProjectPolicy(id: draft.id, policy: $0) }
            }
        }
    }
}

private struct WorkspaceReadingList: View {
    let timeline: WorkspaceGrowthTimeline
    @State private var expanded = false

    var body: some View {
        if let last = timeline.points.last, timeline.points.contains(where: { $0.bytes != nil }) {
            if let baseline = timeline.postCleanupBaseline, let before = baseline.bytes, let after = last.bytes, last.id != baseline.id {
                Text(AppStrings.growthSinceCleanup(AppStrings.freeSpaceChange(before: before, after: after)))
            }
            DisclosureGroup(AppStrings.workspaceReadings(timeline.points.count, increases: timeline.increases), isExpanded: $expanded) {
                let maximum = max(1, timeline.points.compactMap(\.bytes).max() ?? 0)
                ForEach(timeline.points.reversed()) { point in
                    let date = point.date.formatted(date: .abbreviated, time: .shortened)
                    LabeledContent {
                        HStack {
                            if let bytes = point.bytes {
                                ProgressView(value: Double(bytes) / Double(maximum)).progressViewStyle(.linear)
                                    .frame(width: 90).accessibilityHidden(true)
                            }
                            Text(point.bytes.map(StorageFormat.preciseBytes) ?? AppStrings.unknownSize).monospacedDigit()
                        }
                    } label: {
                        Text(point.isPostCleanupBaseline ? AppStrings.growthBaselineAfterCleanup(date) : date)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } else {
            Text(AppStrings.workspaceNoReadings).foregroundStyle(.secondary)
        }
    }
}
