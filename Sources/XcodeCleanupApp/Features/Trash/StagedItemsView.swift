//
//  StagedItemsView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import SwiftUI
import XcodeCleanupCore

struct StagedItemsView: View {
    let model: CleanupModel
    @Environment(\.scenePhase) private var scenePhase

    private var groups: [StagedSession] {
        Dictionary(grouping: model.stagedItems) { item in
            item.cleanupSessionID ?? "legacy-\(Calendar.current.startOfDay(for: item.stagedAt).timeIntervalSince1970)"
        }
        .map { StagedSession(id: $0.key, items: $0.value) }
        .sorted { $0.date > $1.date }
    }

    var body: some View {
        let selected = model.selectedStagedActionItems
        let availableIDs = Set(model.stagedItems.filter { model.stagedInventory.states[$0] == .present }.map(\.id))
        let selectedSize = StorageFormat.bytes(StagedTrashReview(items: selected)?.bytes ?? 0)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(AppStrings.stagedTitle, systemImage: "trash")
                        .font(.title2.bold())
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text(model.verifiedStagedCount == nil ? AppStrings.StagedActions.presence(nil) :
                                StorageFormat.bytes(model.bytes(for: .staged))).font(.title2.monospacedDigit())
                        Text(AppStrings.stillInTrash).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(AppStrings.trashAccounting).foregroundStyle(.secondary)
                HStack {
                    Button(AppStrings.selectAll) { model.selectedStagedIDs = availableIDs }
                        .disabled(availableIDs.isEmpty || model.selectedStagedIDs == availableIDs)
                    Button(AppStrings.clearSelection) { model.selectedStagedIDs = [] }
                        .disabled(model.selectedStagedIDs.isEmpty)
                    Spacer()
                    Text(AppStrings.StagedActions.summary(count: selected.count, size: selectedSize))
                        .font(.callout)
                    Button(AppStrings.StagedActions.deletePermanently, role: .destructive) {
                        model.presentStagedDeletion(for: selected)
                    }
                    .help(AppStrings.StagedActions.reviewHint)
                    .accessibilityHint(AppStrings.StagedActions.reviewHint)
                    .disabled(selected.isEmpty || !model.canOpenStagedActions)
                }
                .disabled(!model.canOpenStagedActions)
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
                            if group.items.count > 1, BatchRestorePlan(items: group.items) != nil {
                                Button(AppStrings.reviewRestore(group.items.count)) { model.reviewSessionRestore(group.items) }
                                    .disabled(!model.canOpenStagedActions)
                            }
                            ForEach(group.items) { item in
                                StagedItemRow(item: item, model: model,
                                    targets: model.stagedActionItems(for: item, selectedItems: selected),
                                    targetSize: model.selectedStagedIDs.contains(item.id) ? selectedSize : StorageFormat.bytes(item.logicalBytes))
                            }
                        }
                    }
                    .padding(20)
                }
            }
            Divider()
            HStack {
                Button(AppStrings.openTrash, action: model.openTrash)
                Button(AppStrings.StagedActions.verify) {
                    Task { await model.stagedInventory.refresh(model.stagedItems) }
                }
                Spacer()
                Button(AppStrings.revealAudit, action: model.revealAudit).disabled(model.auditSession == nil)
            }
            .padding(14)
        }
        .task(id: model.stagedItems) { await model.stagedInventory.refresh(model.stagedItems) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.stagedInventory.refresh(model.stagedItems) } }
        }
    }

}

private struct StagedItemRow: View {
    let item: StagedTrashItem
    let model: CleanupModel
    let targets: [StagedTrashItem]
    let targetSize: String

    var body: some View {
        let presence = model.stagedInventory.states[item]
        let status = AppStrings.StagedActions.presence(presence)
        HStack(spacing: 12) {
            Toggle(isOn: Binding(
                get: { model.selectedStagedIDs.contains(item.id) },
                set: { checked in
                    guard model.canOpenStagedActions, presence == .present else { return }
                    if checked { model.selectedStagedIDs.insert(item.id) } else { model.selectedStagedIDs.remove(item.id) }
                }
            )) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.label).font(.headline)
                        Text(status).font(.callout)
                        Text(item.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        if item.originalPath == nil {
                            Text(AppStrings.restoreUnavailable).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 10)
                    Text(StorageFormat.bytes(item.logicalBytes)).font(.headline.monospacedDigit())
                }
                .contentShape(Rectangle())
            }
            .toggleStyle(.checkbox)
            .accessibilityLabel(AppStrings.StagedActions.row(label: item.label, status: status))
            .disabled(presence != .present)

            if presence == .present {
                Menu {
                    actions
                } label: {
                    Label(AppStrings.StagedActions.actions, systemImage: "ellipsis.circle")
                }
                .fixedSize()
                .accessibilityLabel(AppStrings.StagedActions.menuLabel(for: item.label))
                .accessibilityHint(scopeDescription)
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        .contextMenu { if presence == .present { actions } }
        .disabled(!model.canOpenStagedActions)
    }

    private var scopeDescription: String {
        AppStrings.StagedActions.menuScope(count: targets.count, size: targetSize)
    }

    @ViewBuilder private var actions: some View {
        Text(scopeDescription)
        Divider()
        Button(AppStrings.StagedActions.reveal(count: targets.count)) { model.revealStagedItems(targets) }
            .disabled(!model.canOpenStagedActions || targets.isEmpty)
        Button(targets.count > 1 ? AppStrings.StagedActions.restoreOneAtATime : AppStrings.restore) {
            if let target = model.restorableStagedItem(in: targets) { model.presentRestore(target) }
        }
        .disabled(!model.canOpenStagedActions || model.restorableStagedItem(in: targets) == nil)
        Divider()
        Button(AppStrings.StagedActions.deletion(count: targets.count), role: .destructive) {
            model.presentStagedDeletion(for: targets)
        }
        .disabled(!model.canOpenStagedActions || targets.isEmpty)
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
    @State private var uncheckedIDs: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(AppStrings.stagedReviewTitle).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(AppStrings.stagedReviewMessage).foregroundStyle(.secondary)
            ReviewSelectionControls(items: review.items, size: \.logicalBytes, uncheckedIDs: $uncheckedIDs)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(review.items) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                ReviewItemCheckbox(label: item.label, id: item.id, uncheckedIDs: $uncheckedIDs)
                                Spacer()
                                Text(StorageFormat.bytes(item.logicalBytes))
                            }
                            Text(item.path).font(.caption).textSelection(.enabled)
                        }
                        Divider()
                    }
                }
            }
            if !checkedIDs.isEmpty && !isCurrent {
                Label(AppStrings.stagedSelectionChanged, systemImage: "exclamationmark.triangle")
            }
            HStack {
                Button(AppStrings.cancel, role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(AppStrings.deletePermanently, role: .destructive) {
                    if model.deleteStagedPermanently(review, checkedIDs: checkedIDs) { dismiss() }
                }
                .disabled(model.isWorking || !isCurrent)
            }
        }
        .padding(24)
        .frame(width: 700, height: 510)
    }

    private var checkedIDs: Set<String> { Set(review.items.map(\.id)).subtracting(uncheckedIDs) }

    private var isCurrent: Bool {
        guard let checked = review.checkedItems(checkedIDs) else { return false }
        return checked.matches(currentItems: model.stagedItems) && checked.items.allSatisfy { model.stagedInventory.states[$0] == .present }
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
                .disabled(model.isWorking || !model.stagedItems.contains(item) || model.stagedInventory.states[item] != .present)
            }
        }
        .padding(24)
        .frame(width: 600)
    }
}
