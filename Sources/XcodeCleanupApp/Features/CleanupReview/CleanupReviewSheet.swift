//  CleanupReviewSheet.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import SwiftUI
import XcodeCleanupCore

struct CleanupReviewSheet: View {
    let review: CleanupReview
    let model: CleanupModel

    @Environment(\.dismiss) private var dismiss
    @State private var showSimulatorConfirmation = false
    @State private var uncheckedIDs: Set<String> = []

    private var isCritical: Bool { review.scope == .criticalSpace }
    private var checked: [CleanupCandidate] { review.candidates.filter { !uncheckedIDs.contains($0.id) } }

    var body: some View {
        let current = model.isCurrent(review)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(isCritical ? AppStrings.criticalReviewTitle : (review.requestsPermanentReview ? AppStrings.permanentStepTitle : (review.isRecommendedOnly ? AppStrings.quickCleanupTitle : AppStrings.reviewCleanup)))
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                if isCritical {
                    Text(AppStrings.StagedActions.summary(count: checked.count, size: StorageFormat.bytes(checked.reduce(0) { $0 + $1.bytes })))
                        .font(.headline)
                } else {
                    Text(AppStrings.reviewSummary(itemCount: review.candidates.count, size: StorageFormat.bytes(review.bytes)))
                        .font(.headline)
                }
                if case .recovered(let previous) = review.scope {
                    Text(AppStrings.recoveredSelection(review.candidates.count, previous)).font(.subheadline)
                }
                if isCritical {
                    Text(AppStrings.criticalReviewDetail).font(.subheadline)
                } else {
                    Text(review.requestsPermanentReview ? AppStrings.permanentStepDetail : (review.isRecommendedOnly ? AppStrings.quickReviewMessage : AppStrings.reviewOnlyMessage))
                        .foregroundStyle(.secondary)
                }
                if !review.trashCandidates.isEmpty {
                    Text(AppStrings.cleanupBusyReview).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(20)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    reviewSection(
                        isCritical ? AppStrings.criticalItemsSection : AppStrings.reviewTrashSection,
                        message: isCritical ? AppStrings.criticalItemsMessage : AppStrings.reviewTrashMessage,
                        candidates: review.trashCandidates
                    )
                    reviewSection(
                        AppStrings.reviewSimulatorSection,
                        message: AppStrings.reviewSimulatorMessage,
                        candidates: review.irreversibleCandidates
                    )
                }
                .padding(20)
            }
            .frame(height: 320)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                if !current {
                    Label(AppStrings.reviewChangedMessage, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button(review.scope == .selection ? AppStrings.backToSelection : AppStrings.cancel, role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    if isCritical {
                        Button(AppStrings.moveToTrash) { applyChecked(permanently: false) }
                            .disabled(checked.isEmpty || !current)
                        Button(AppStrings.StagedActions.deletePermanently, role: .destructive) { applyChecked(permanently: true) }
                            .disabled(checked.isEmpty || !current)
                    } else if review.irreversibleCandidates.isEmpty {
                        Button(trashConfirmationTitle, role: .destructive) {
                            apply(allowIrreversible: false)
                        }
                        .disabled(!current)
                    } else {
                        Button(AppStrings.confirmSimulatorDeletion) {
                            showSimulatorConfirmation = true
                        }
                        .disabled(!current)
                    }
                }
            }
            .padding(20)
        }
        .frame(width: 640)
        .alert(AppStrings.simulatorDeleteTitle, isPresented: $showSimulatorConfirmation) {
            Button(AppStrings.cancel, role: .cancel) {}
                .keyboardShortcut(.defaultAction)
            Button(
                review.trashCandidates.isEmpty
                    ? AppStrings.reviewSimulatorSection
                    : AppStrings.moveAndDeleteSimulatorData,
                role: .destructive
            ) {
                apply(allowIrreversible: true)
            }
        } message: {
            Text(AppStrings.simulatorConfirmation(
                simulatorCount: review.irreversibleCandidates.count,
                trashCount: review.trashCandidates.count
            ))
        }
    }

    @ViewBuilder
    private func reviewSection(
        _ title: String,
        message: String,
        candidates: [CleanupCandidate]
    ) -> some View {
        if !candidates.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .foregroundStyle(.secondary)
                ForEach(candidates) { candidate in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            if isCritical {
                                Toggle(candidate.label, isOn: Binding(get: { !uncheckedIDs.contains(candidate.id) }, set: { on in
                                    if on { uncheckedIDs.remove(candidate.id) } else { uncheckedIDs.insert(candidate.id) }
                                }))
                                .toggleStyle(.checkbox)
                                .font(.headline)
                            } else {
                                Text(candidate.label).font(.headline)
                            }
                            RiskBadge(risk: candidate.risk)
                            Spacer(minLength: 8)
                            Text(StorageFormat.bytes(candidate.bytes))
                                .monospacedDigit()
                        }
                        Text(candidate.reason)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let path = candidate.path {
                            DetailLine(title: AppStrings.path, value: path)
                        }
                        if let identifier = candidate.identifier {
                            DetailLine(title: AppStrings.simulatorID, value: identifier)
                        }
                        if let deviceSet = candidate.deviceSet {
                            DetailLine(title: AppStrings.simulatorDeviceSet, value: deviceSet)
                        }
                        DetailLine(title: AppStrings.regenerationCost, value: candidate.regenerationCost)
                    }
                    .padding(12)
                    .background(.quaternary.opacity(0.55), in: .rect(cornerRadius: 10))
                    .accessibilityElement(children: .contain)
                }
            }
        }
    }

    private func apply(allowIrreversible: Bool) {
        // The model dismisses this review and may present the exact Trash receipts next.
        _ = model.applyReviewedSelection(review, allowIrreversible: allowIrreversible)
    }

    private func applyChecked(permanently: Bool) {
        _ = model.applyCriticalSelection(review, checkedIDs: Set(checked.map(\.id)), permanently: permanently)
    }

    private var trashConfirmationTitle: String {
        if review.requestsPermanentReview { return AppStrings.stageAndContinue }
        switch review.scope {
        case .recommended: return AppStrings.moveSafeToTrash
        case .row: return AppStrings.moveOne
        case .selection, .projectBundles, .recovered, .spaceGoal, .criticalSpace: return AppStrings.moveToTrash
        }
    }
}
