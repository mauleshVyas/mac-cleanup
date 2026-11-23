//  CandidateRow.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import SwiftUI
import XcodeCleanupCore

struct CandidateRow: View {
    let candidate: CleanupCandidate
    let isSelected: Bool
    let isWorking: Bool
    let toggle: () -> Void
    let reveal: () -> Void
    let exclude: () -> Void
    let guidance: () -> Void

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Button(action: toggle) {
                    Image(systemName: selectionSymbol)
                        .font(.title3)
                        .foregroundStyle(selectionColor)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .disabled(!candidate.isActionable || isWorking)
                .accessibilityLabel(AppStrings.candidateAccessibilityLabel(
                    label: candidate.label,
                    size: StorageFormat.bytes(candidate.bytes),
                    risk: candidate.risk.displayName
                ))
                .accessibilityHint(
                    candidate.isActionable
                        ? AppStrings.selectCandidateHint
                        : AppStrings.protectedCandidateHint
                )

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(candidate.label)
                            .font(.headline)
                            .lineLimit(1)
                        RiskBadge(risk: candidate.risk)
                    }
                    Text(candidate.reason)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(isExpanded ? nil : 2)
                }

                Spacer(minLength: 16)

                Text(StorageFormat.bytes(candidate.bytes))
                    .font(.title3.monospacedDigit().bold())
                    .foregroundStyle(candidate.isActionable ? .primary : .secondary)
                    .frame(minWidth: 90, alignment: .trailing)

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
                        DetailLine(title: AppStrings.simulatorID, value: identifier)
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
                    if !candidate.isActionable {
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
        .contextMenu {
            if candidate.path != nil {
                Button(AppStrings.revealInFinder, action: reveal)
                Button(AppStrings.neverSuggest, action: exclude)
                    .disabled(isWorking)
            }
        }
    }

    private var selectionSymbol: String {
        guard candidate.isActionable else { return "lock.fill" }
        return isSelected ? "checkmark.circle.fill" : "circle"
    }

    private var selectionColor: Color {
        guard candidate.isActionable else { return .secondary }
        return isSelected ? .accentColor : .secondary
    }
}
