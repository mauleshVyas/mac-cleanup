//  FreeSpacePlannerView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import SwiftUI
import XcodeCleanupCore

extension CleanupModel {
    func freeSpacePlan(target: UInt64) -> FreeSpacePlan {
        let available = VolumeCapacity.usedBytes(free: freeBytes, total: totalBytes) == nil ? nil : freeBytes
        return FreeSpacePlan(targetBytes: target, availableBytes: available,
                             candidates: isDiscoveryCurrent && target <= (totalBytes ?? 0) ? candidates : [],
                             volumeDevice: plannerVolumeDevice)
    }

    func reviewSpacePlan(target: UInt64, shown: [CleanupCandidate]) {
        guard canReviewCandidateActions, let auditSession else { return }
        storage.refresh()
        let current = freeSpacePlan(target: target).suggested
        guard current == shown else { statusMessage = AppStrings.goalChanged; return }
        presentedReview = CleanupReview(auditURL: auditSession.auditURL, candidates: current, scope: .spaceGoal(target))
    }
}

struct FreeSpacePlannerView: View {
    let model: CleanupModel
    @State private var input = "15"
    @State private var expanded = false

    private var target: UInt64? {
        let digits = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard digits.utf8.allSatisfy({ (48...57).contains($0) }), let gib = UInt64(digits), gib > 0 else { return nil }
        let product = gib.multipliedReportingOverflow(by: 1_073_741_824)
        return product.overflow ? nil : product.partialValue
    }

    var body: some View {
        GroupBox {
            DisclosureGroup(AppStrings.goalTitle, isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent(AppStrings.goalField) {
                        TextField(AppStrings.goalField, text: $input).labelsHidden()
                            .textFieldStyle(.roundedBorder).frame(width: 80)
                    }
                    if let target {
                        let plan = model.freeSpacePlan(target: target)
                        if plan.shortfall == nil { Text(AppStrings.goalUnknown) }
                        else if let capacity = model.totalBytes, target > capacity { Text(AppStrings.goalTooLarge) }
                        else if plan.shortfall == 0 { Text(AppStrings.goalMet) }
                        else if !model.isDiscoveryCurrent {
                            Text(AppStrings.freshScanRequired)
                            Button(AppStrings.scanNow, action: model.scan).disabled(!model.canStartQuickCleanup)
                        } else if model.plannerVolumeDevice == nil { Text(AppStrings.goalVolumeUnknown) }
                        else if let needed = plan.shortfall {
                            Text(AppStrings.goalShortfall(StorageFormat.preciseBytes(needed)))
                            if plan.suggested.isEmpty { Text(AppStrings.goalNoSuggestions) }
                            else {
                                Text(AppStrings.goalEstimate(plan.suggested.count, StorageFormat.preciseBytes(plan.estimatedBytes)))
                                if let rest = plan.stillNeeded, rest > 0 {
                                    Text(AppStrings.goalInsufficient(StorageFormat.preciseBytes(rest)))
                                }
                                Button(AppStrings.goalReview) { model.reviewSpacePlan(target: target, shown: plan.suggested) }
                                    .disabled(!model.canReviewCandidateActions)
                            }
                        }
                    } else { Text(AppStrings.goalInvalid) }
                    Text(AppStrings.goalNote).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.top, 6).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(6)
        }
    }
}
