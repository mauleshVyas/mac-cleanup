//
//  ProjectBundleReviewView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.
//
import SwiftUI
import XcodeCleanupCore

struct ProjectBundleReviewView: View {
    let model: CleanupModel
    let workspaceID: String

    var body: some View {
        if model.isScanning {
            ProgressView(AppStrings.scanning)
        } else if !model.isDiscoveryCurrent {
            ContentUnavailableView {
                Label(AppStrings.freshScanRequired, systemImage: "arrow.clockwise")
            } actions: {
                Button(AppStrings.scanNow, action: model.scan)
                    .disabled(model.isWorking || model.savedPreferencesUnreadable || !model.preferences.invalidProjectPolicyIDs.isEmpty)
            }
        } else if let findings = model.projectBundleFindings(for: workspaceID) {
            ProjectBundleChecklist(findings: findings, canReview: model.canStartQuickCleanup) { ids in
                model.reviewProjectBundles(id: workspaceID, chosen: ids)
            }
            .id(model.auditSession?.auditURL)
        } else {
            ContentUnavailableView {
                Label(workspaceID, systemImage: "shippingbox")
            } description: { Text(AppStrings.budgetUnavailable) }
        }
    }
}

private struct ProjectBundleChecklist: View {
    let findings: ProjectBundleFindings
    let canReview: Bool
    let review: (Set<String>) -> Void
    // Local to this audit and workspace: never inherit the browser's checked items.
    @State private var unchecked = Set<String>()
    private var chosen: [CleanupCandidate] { findings.eligible.filter { !unchecked.contains($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(findings.workspace.name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(AppStrings.projectBundleSummary(findings.workspace.provider,
                used: StorageFormat.bytes(findings.workspace.bytes ?? 0),
                budget: StorageFormat.bytes(findings.workspace.maximumBytes ?? 0)))
                .foregroundStyle(.secondary)
            List {
                Section(AppStrings.eligibleBundleHeading) {
                    if findings.eligible.isEmpty { Text(AppStrings.noEligibleBundles) }
                    ForEach(findings.eligible) { item in
                        Toggle(isOn: Binding(get: { !unchecked.contains(item.id) }, set: { checked in
                            if checked { unchecked.remove(item.id) } else { unchecked.insert(item.id) }
                        })) {
                            LabeledContent(URL(fileURLWithPath: item.path ?? item.label).lastPathComponent,
                                           value: StorageFormat.bytes(item.bytes))
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                Section(AppStrings.keepingBundleHeading) {
                    if findings.keeping.isEmpty { Text(AppStrings.noKeptBundles) }
                    ForEach(findings.keeping) { item in
                        VStack(alignment: .leading) {
                            Label(item.name, systemImage: "lock")
                            Text(item.reason).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            let selection = chosen
            Button(AppStrings.reviewChosenBundles(selection.count,
                StorageFormat.bytes(CleanupNotificationPolicy.totalBytes(selection.map(\.bytes))))) {
                review(Set(selection.map(\.id)))
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canReview || selection.isEmpty)
        }
        .padding()
    }
}
