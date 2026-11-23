//
//  StagedItemsView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import SwiftUI
import XcodeCleanupCore

struct StagedItemsView: View {
    @Bindable var model: CleanupModel

    private var groups: [StagedSession] {
        Dictionary(grouping: model.stagedItems) { item in
            item.cleanupSessionID ?? "legacy-\(Calendar.current.startOfDay(for: item.stagedAt).timeIntervalSince1970)"
        }
        .map { StagedSession(id: $0.key, items: $0.value) }
        .sorted { $0.date > $1.date }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(AppStrings.stagedTitle, systemImage: "trash")
                        .font(.title2.bold())
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text(StorageFormat.bytes(model.bytes(for: .staged))).font(.title2.monospacedDigit())
                        Text(AppStrings.stillInTrash).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(AppStrings.trashAccounting).foregroundStyle(.secondary)
                HStack {
                    Button(AppStrings.selectAll) { model.selectedStagedIDs = Set(model.stagedItems.map(\.id)) }
                    Button(AppStrings.clearSelection) { model.selectedStagedIDs = [] }
                        .disabled(model.selectedStagedIDs.isEmpty)
                    Spacer()
                    Text(AppStrings.reviewSummary(itemCount: model.selectedStagedItems.count,
                        size: StorageFormat.bytes(model.selectedStagedItems.reduce(0) { $0 + $1.logicalBytes })))
                        .font(.callout)
                    Button(AppStrings.reviewStagedDeletion, action: model.presentStagedDeletion)
                        .disabled(model.selectedStagedItems.isEmpty)
                }
                .disabled(model.isWorking || model.isPresentingPrompt)
            }
            .padding(20)
            Divider()
            if groups.isEmpty {
                ContentUnavailableView(AppStrings.noStagedTitle, systemImage: "trash",
                    description: Text(AppStrings.noStagedMessage))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(groups) { group in
                            Text(AppStrings.cleanupSession(group.date.formatted(date: .abbreviated, time: .shortened)))
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(group.items) { item in
                                stagedRow(item)
                            }
                        }
                    }
                    .padding(20)
                }
            }
            Divider()
            HStack {
                Button(AppStrings.openTrash, action: model.openTrash)
                Spacer()
                Button(AppStrings.revealAudit, action: model.revealAudit).disabled(model.auditSession == nil)
            }
            .padding(14)
        }
    }

    private func stagedRow(_ item: StagedTrashItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle(AppStrings.selectStaged, isOn: Binding(
                get: { model.selectedStagedIDs.contains(item.id) },
                set: { if $0 { model.selectedStagedIDs.insert(item.id) } else { model.selectedStagedIDs.remove(item.id) } }
            ))
            .labelsHidden()
            .accessibilityLabel(AppStrings.selectStagedLabel(item.label))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.label).font(.headline)
                Text(item.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                if item.originalPath == nil {
                    Text(AppStrings.restoreUnavailable).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 10)
            VStack(alignment: .trailing, spacing: 8) {
                Text(StorageFormat.bytes(item.logicalBytes)).font(.headline.monospacedDigit())
                HStack {
                    Button(AppStrings.revealInFinder) { model.reveal(item) }
                    Button(AppStrings.restore) { model.presentRestore(item) }
                        .disabled(item.originalPath == nil)
                        .accessibilityLabel(AppStrings.restoreLabel(item.label))
                }
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        .disabled(model.isWorking || model.isPresentingPrompt)
    }
}

private struct StagedSession: Identifiable {
    let id: String
    let items: [StagedTrashItem]
    var date: Date { items.map(\.stagedAt).min() ?? .distantPast }
}

struct StagedDeletionReviewSheet: View {
    let model: CleanupModel
    let review: StagedTrashReview
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(AppStrings.stagedReviewTitle).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(AppStrings.stagedReviewMessage).foregroundStyle(.secondary)
            Text(AppStrings.reviewSummary(itemCount: review.items.count, size: StorageFormat.bytes(review.bytes)))
                .font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(review.items) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.label).font(.headline)
                                Spacer()
                                Text(StorageFormat.bytes(item.logicalBytes))
                            }
                            Text(item.path).font(.caption).textSelection(.enabled)
                        }
                        Divider()
                    }
                }
            }
            if !review.matches(currentItems: model.stagedItems) {
                Label(AppStrings.stagedSelectionChanged, systemImage: "exclamationmark.triangle")
            }
            HStack {
                Button(AppStrings.cancel, role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(AppStrings.deletePermanently, role: .destructive) {
                    if model.deleteStagedPermanently(review) { dismiss() }
                }
                .disabled(model.isWorking || !review.matches(currentItems: model.stagedItems))
            }
        }
        .padding(24)
        .frame(width: 700, height: 510)
    }
}

struct RestoreReviewSheet: View {
    let model: CleanupModel
    let item: StagedTrashItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(AppStrings.restoreTitle).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(AppStrings.restoreMessage).foregroundStyle(.secondary)
            Text(item.label).font(.headline)
            Text(AppStrings.originalLocation).font(.caption.bold())
            Text(item.originalPath ?? AppStrings.restoreUnavailable).textSelection(.enabled)
            HStack {
                Button(AppStrings.cancel, role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(AppStrings.restoreConfirm) {
                    if model.restoreReviewedItem(item) { dismiss() }
                }
                .disabled(model.isWorking || !model.stagedItems.contains(item))
            }
        }
        .padding(24)
        .frame(width: 600)
    }
}
