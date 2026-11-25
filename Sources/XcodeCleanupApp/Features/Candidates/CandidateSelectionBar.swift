//
//  CandidateSelectionBar.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.
//

import SwiftUI
import XcodeCleanupCore

struct CandidateActionSummary {
    let count: Int
    let hasTrash: Bool
    let hasSimulator: Bool
    init(_ candidates: [CleanupCandidate]) {
        count = candidates.count
        hasTrash = candidates.contains { $0.action == "trash-path" }
        hasSimulator = candidates.contains(where: \.isIrreversible)
    }
    var primaryTitle: String {
        if hasTrash && hasSimulator { return AppStrings.mixedAction(count) }
        return hasSimulator ? AppStrings.permanentAction(count) : AppStrings.trashAction(count)
    }
    var offersPermanentChoice: Bool { hasTrash && !hasSimulator }
}

struct CandidateSelectionBar: View {
    let model: CleanupModel

    var body: some View {
        let items = model.selectedCandidates
        if !items.isEmpty {
            let actions = CandidateActionSummary(items)
            VStack(spacing: 0) {
                Divider()
                ViewThatFits(in: .horizontal) {
                    HStack { summary(items); Spacer(); buttons(actions) }
                    VStack(alignment: .leading, spacing: 8) { summary(items); buttons(actions) }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(.bar)
        }
    }

    private func summary(_ items: [CleanupCandidate]) -> some View {
        VStack(alignment: .leading) {
            Text(AppStrings.selectedScope(items.count)).font(.headline)
            Text(StorageFormat.bytes(CleanupNotificationPolicy.totalBytes(items.map(\.bytes))))
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func buttons(_ actions: CandidateActionSummary) -> some View {
        HStack {
            Button(AppStrings.clearSelection, action: model.clearSelection)
            if actions.offersPermanentChoice {
                Button(AppStrings.permanentAction(actions.count), role: .destructive) {
                    model.presentCandidateAction(permanently: true)
                }
                .disabled(!model.canReviewCandidateActions)
            }
            Button(actions.primaryTitle, action: model.presentSelectedReview)
                .buttonStyle(.borderedProminent)
                .disabled(!model.canReviewCandidateActions)
        }
        .fixedSize(horizontal: true, vertical: false)
        .disabled(model.isWorking || model.isPresentingPrompt)
    }
}
