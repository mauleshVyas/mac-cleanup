//  CandidateRow.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import SwiftUI
import XcodeCleanupCore

struct CandidateRow: View {
    let candidate: CleanupCandidate
    let model: CleanupModel
    let selection: CandidateActionSummary

    private var isSelected: Bool { model.selectedIDs.contains(candidate.id) }
    private var isWorking: Bool { model.isWorking || model.isPresentingPrompt || !model.isDiscoveryCurrent }
    private func reveal() { model.reveal(candidate) }
    private func guidance() { model.destination = .guidance }
    private var applicationRow: Bool { model.destination == .applications && candidate.area == .applications }
    private var canOfferUninstall: Bool { model.offersUninstall(candidate) }

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                if candidate.isActionable {
                    Toggle(isOn: Binding(get: { isSelected }, set: { value in
                        if value != isSelected { model.toggleSelection(candidate) }
                    })) {
                        rowLabel.contentShape(Rectangle())
                    }
                    .toggleStyle(.checkbox)
                    .disabled(isWorking)
                    .accessibilityLabel(AppStrings.candidateAccessibilityLabel(
                        label: candidate.label, size: StorageFormat.bytes(candidate.bytes), risk: candidate.risk.displayName))
                    .accessibilityHint(AppStrings.selectCandidateHint)
                } else {
                    Image(systemName: canOfferUninstall ? "app" : "lock.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                    rowLabel
                }

                Spacer(minLength: 16)

                Text(StorageFormat.bytes(candidate.bytes))
                    .font(.title3.monospacedDigit().bold())
                    .foregroundStyle(candidate.isActionable ? .primary : .secondary)
                    .frame(minWidth: 90, alignment: .trailing)

                if canOfferUninstall { uninstallAction }
                Menu(AppStrings.actionsMenu) { actions }
                    .fixedSize()
                    .accessibilityLabel(AppStrings.actionsFor(candidate.label))

                Button {
                    isExpanded.toggle()
                } label: {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppStrings.detailsFor(candidate.label))
                .accessibilityValue(isExpanded ? AppStrings.detailsExpanded : AppStrings.detailsCollapsed)
            }
            .padding(14)

            if isExpanded {
                Divider()
                    .padding(.leading, 50)
                VStack(alignment: .leading, spacing: 10) {
                    if let path = candidate.path {
                        DetailLine(title: AppStrings.path, value: path)
                    }
                    if let identifier = candidate.identifier {
                        DetailLine(title: candidate.area == .applications ? AppStrings.appBundleID : AppStrings.simulatorID, value: identifier)
                    }
                    DetailLine(
                        title: AppStrings.regenerationCost,
                        value: candidate.regenerationCost
                    )
                    if !candidate.evidence.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(AppStrings.evidence)
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                            ForEach(candidate.evidence, id: \.self) { evidence in
                                Label(evidence, systemImage: "checkmark.circle")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if candidate.path != nil {
                        Button(AppStrings.revealInFinder, action: reveal)
                            .controlSize(.small)
                    }
                    if !candidate.isActionable && !applicationRow {
                        Button(AppStrings.scanGuidance, action: guidance).controlSize(.small)
                    }
                }
                .padding(.horizontal, 50)
                .padding(.bottom, 14)
            }
        }
        .background(isSelected ? Color.accentColor.opacity(0.11) : Color.secondary.opacity(0.055))
        .clipShape(.rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(isSelected ? Color.accentColor.opacity(0.55) : Color.clear)
        }
        .contentShape(Rectangle())
        .contextMenu { actions }
    }

    private var rowLabel: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(candidate.label)
                    .font(.headline)
                    .lineLimit(1)
                if !applicationRow { RiskBadge(risk: candidate.risk) }
            }
            Text(applicationRow && !canOfferUninstall ? AppStrings.appMoveUnavailable : candidate.reason)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(isExpanded ? nil : 2)
        }
    }

    private var uninstallAction: some View {
        Button(AppStrings.appUninstall) { Task { await model.reviewUninstall(candidate) } }
            .accessibilityLabel(AppStrings.uninstallLabel(candidate.label))
            .disabled(!model.canReviewCandidateActions)
    }

    @ViewBuilder private var actions: some View {
        if canOfferUninstall {
            uninstallAction
        } else if candidate.isActionable {
            let targets = isSelected ? selection : CandidateActionSummary([candidate])
            Button(targets.count == 1 && candidate.id.hasPrefix("derived-project:")
                   ? AppStrings.reviewProjectDerivedData : targets.primaryTitle) { model.presentCandidateAction(on: candidate) }
                .disabled(!model.canReviewCandidateActions)
            if targets.offersPermanentChoice {
                Button(AppStrings.permanentAction(targets.count), role: .destructive) {
                    model.presentCandidateAction(on: candidate, permanently: true)
                }
                .disabled(!model.canReviewCandidateActions)
            }
            Divider()
            Button(isSelected ? AppStrings.deselectRow : AppStrings.selectRow) { model.toggleSelection(candidate) }
                .disabled(isWorking)
        } else if !applicationRow {
            Button(AppStrings.scanGuidance, action: guidance)
        }
        if candidate.path != nil {
            if candidate.isActionable || !applicationRow || canOfferUninstall { Divider() }
            Button(AppStrings.revealInFinder, action: reveal)
            Button(AppStrings.neverSuggest) { if let path = candidate.path { model.excludePath(path) } }
                .disabled(isWorking)
        }
    }
}
