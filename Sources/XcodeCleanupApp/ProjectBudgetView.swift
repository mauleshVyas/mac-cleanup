//
//  ProjectBudgetView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import SwiftUI
import XcodeCleanupCore

struct ProjectPolicyDraft: Identifiable {
    let id: String
    let name: String
    let policy: ProjectRetentionPolicy
}

struct ProjectBudgetSettingsView: View {
    @Bindable var model: CleanupModel

    private var visibleWorkspaces: [TestProductWorkspace] {
        let query = model.projectSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? model.projectWorkspaces : model.projectWorkspaces.filter {
            $0.name.localizedStandardContains(query) || $0.provider.localizedStandardContains(query)
        }
    }

    var body: some View {
        Form {
            if !model.preferences.invalidProjectPolicyIDs.isEmpty {
                Section(AppStrings.invalidRulesTitle) {
                    Text(AppStrings.invalidProjectRules)
                    ForEach(model.preferences.invalidProjectPolicyIDs, id: \.self) { id in
                        HStack {
                            Text(id)
                            Spacer()
                            Button(AppStrings.useDefaultRules) { model.saveProjectPolicy(id: id, policy: nil) }
                                .accessibilityLabel(AppStrings.defaultProjectLabel(id))
                        }
                    }
                }
            }
            Section {
                TextField(AppStrings.searchProjects, text: $model.projectSearchText)
                Text(AppStrings.projectBudgetsDetail).foregroundStyle(.secondary)
                if !model.isDiscoveryCurrent { Text(AppStrings.freshScanRequired).font(.caption) }
                Button(AppStrings.scanNow, action: model.scan)
            }
            if visibleWorkspaces.isEmpty {
                Section {
                    Text(model.projectWorkspaces.isEmpty ? AppStrings.noProjects : AppStrings.noMatchingProjects)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(visibleWorkspaces) { workspace in
                Section {
                    ProjectBudgetRow(workspace: workspace, policy: model.preferences.policy(for: workspace.id),
                                     custom: model.preferences.projectPolicies[workspace.id] != nil,
                                     isCurrent: model.isDiscoveryCurrent,
                                     edit: { model.editProject(workspace) },
                                     reset: { model.saveProjectPolicy(id: workspace.id, policy: nil) })
                }
            }
            if !model.missingProjectPolicies.isEmpty {
                Section(AppStrings.savedProjectRules) {
                    ForEach(model.missingProjectPolicies, id: \.self) { id in
                        HStack {
                            Text(id).textSelection(.enabled)
                            Spacer()
                            Button(AppStrings.useDefaultRules) { model.saveProjectPolicy(id: id, policy: nil) }
                                .accessibilityLabel(AppStrings.defaultProjectLabel(id))
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .disabled(model.isWorking || model.isPresentingPrompt)
        .sheet(item: $model.editingProject) { draft in
            ProjectPolicyEditor(draft: draft) { policy in
                model.saveProjectPolicy(id: draft.id, policy: policy)
            }
            .disabled(false)
        }
    }
}

private struct ProjectBudgetRow: View {
    let workspace: TestProductWorkspace
    let policy: ProjectRetentionPolicy
    let custom: Bool
    let isCurrent: Bool
    let edit: () -> Void
    let reset: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(workspace.name).font(.headline).textSelection(.enabled)
            Text(workspace.provider).font(.caption).foregroundStyle(.secondary)
            Text(custom ? AppStrings.customRules : AppStrings.defaultRules).font(.caption.bold())
            Text(AppStrings.projectRuleSummary(policy)).font(.callout)
            Text(AppStrings.projectUsage(workspace.bytes)).font(.callout.monospacedDigit())
            if isCurrent, let maximum = workspace.maximumBytes, let measured = workspace.bytes {
                if measured <= maximum {
                    Label(AppStrings.budgetMet, systemImage: "checkmark.circle")
                } else {
                    Text(AppStrings.budgetExcess(measured - maximum)).font(.callout.bold())
                    Text(AppStrings.budgetEligible(workspace.eligibleBytes)).font(.caption)
                    Text((workspace.remainingBytes ?? .max) > maximum ? AppStrings.budgetUnreachable : AppStrings.budgetCanMeet)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button(AppStrings.editProjectRules, action: edit)
                    .accessibilityLabel(AppStrings.editProjectLabel(workspace.name))
                if custom {
                    Button(AppStrings.useDefaultRules, action: reset)
                        .accessibilityLabel(AppStrings.defaultProjectLabel(workspace.name))
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct ProjectPolicyEditor: View {
    let draft: ProjectPolicyDraft
    let save: (ProjectRetentionPolicy) -> Void
    @State private var policy: ProjectRetentionPolicy
    @Environment(\.dismiss) private var dismiss

    init(draft: ProjectPolicyDraft, save: @escaping (ProjectRetentionPolicy) -> Void) {
        self.draft = draft
        self.save = save
        self.policy = draft.policy
    }

    private var budgetChoices: [UInt64] {
        Array(Set([1, 2, 5, 10, 20, 50, 100].map { UInt64($0) * 1_073_741_824 } + [policy.maximumBytes ?? 10_737_418_240])).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(AppStrings.projectRulesTitle).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(draft.name).font(.headline).textSelection(.enabled)
            Form {
                Picker(AppStrings.keepLatestBundles, selection: $policy.keepLatest) {
                    ForEach(Array(Set([0, 1, 2, 3, 5, 10, policy.keepLatest])).sorted(), id: \.self) {
                        Text(AppStrings.bundles($0)).tag($0)
                    }
                }
                Picker(AppStrings.minimumBundleAge, selection: $policy.minimumAgeHours) {
                    ForEach(Array(Set([1, 6, 24, 72, 168, policy.minimumAgeHours])).sorted(), id: \.self) {
                        Text(AppStrings.hours($0)).tag($0)
                    }
                }
                Toggle(AppStrings.budgetEnabled, isOn: Binding(
                    get: { policy.maximumBytes != nil },
                    set: { policy.maximumBytes = $0 ? 10_737_418_240 : nil }
                ))
                if policy.maximumBytes != nil {
                    Picker(AppStrings.budgetSize, selection: Binding(
                        get: { policy.maximumBytes ?? 10_737_418_240 },
                        set: { policy.maximumBytes = $0 }
                    )) {
                        ForEach(budgetChoices, id: \.self) { Text(AppStrings.budgetGiB($0)).tag($0) }
                    }
                }
            }
            .formStyle(.grouped)
            Text(AppStrings.budgetSafety).font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(AppStrings.cancel, role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(AppStrings.saveProjectRules) { save(policy.normalized); dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 620, height: 440)
    }
}
