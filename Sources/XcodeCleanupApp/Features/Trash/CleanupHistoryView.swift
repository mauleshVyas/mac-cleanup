//  Created by Maulesh Vyas on 26/11/2026.
import SwiftUI
import XcodeCleanupCore

struct CleanupHistoryView: View {
    let model: CleanupModel
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text(AppStrings.sessionHistory).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(AppStrings.journalDetail)
                if model.journal.unreadable { Text(AppStrings.journalUnreadable) }
                if model.journal.entries.isEmpty { Text(AppStrings.journalEmpty).foregroundStyle(.secondary) }
                ForEach(model.journal.entries) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        let kind = switch entry.kind {
                        case .cleanup: AppStrings.moveSession
                        case .permanent: AppStrings.permanentSession
                        case .restore: AppStrings.restoreSession
                        }
                        LabeledContent(kind, value: entry.date.formatted()).font(.headline)
                        Text(entry.kind == .restore ? AppStrings.restoreCounts(entry.restored, entry.unfinished)
                             : AppStrings.cleanupResultCounts(moved: entry.moved, deleted: entry.deleted, skipped: entry.skipped,
                                                              unfinished: entry.unfinished, absent: entry.absent))
                        LabeledContent(AppStrings.receiptFreeChange, value: AppStrings.freeSpaceChange(before: entry.before, after: entry.after))
                        Text(AppStrings.receiptReadings(before: entry.before.map(StorageFormat.preciseBytes) ?? AppStrings.receiptUnmeasured,
                                                        after: entry.after.map(StorageFormat.preciseBytes) ?? AppStrings.receiptUnmeasured))
                            .font(.caption).foregroundStyle(.secondary)
                        if entry.partial { Label(AppStrings.journalInterrupted, systemImage: "exclamationmark.triangle") }
                        if let session = entry.sourceSession {
                            let items = model.remainingReceipts(in: session)
                            if !items.isEmpty {
                                Button(AppStrings.reviewRestore(items.count)) { model.reviewSessionRestore(items) }
                                    .disabled(!model.canOpenStagedActions || BatchRestorePlan(items: items) == nil)
                            }
                        }
                    }
                    Divider()
                }
            }.padding(20)
        }
    }
}

struct SessionRestoreReviewSheet: View {
    let model: CleanupModel
    let review: StagedTrashReview
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(AppStrings.batchTitle).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(AppStrings.batchNote)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(review.items) { item in
                        VStack(alignment: .leading) {
                            Text(item.label).font(.headline)
                            Text(AppStrings.trashLocation(item.path))
                            Text(AppStrings.originalLocation(item.originalPath ?? AppStrings.restoreUnavailable))
                        }.textSelection(.enabled)
                    }
                }
            }
            HStack {
                Button(AppStrings.cancel, role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(AppStrings.batchConfirm) { model.confirmSessionRestore(review) }.disabled(model.isWorking)
            }
        }.padding(20).frame(width: 620, height: 410)
    }
}
