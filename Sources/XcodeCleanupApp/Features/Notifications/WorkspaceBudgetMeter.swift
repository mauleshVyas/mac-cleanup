//
//  WorkspaceBudgetMeter.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.
//
import SwiftUI
import XcodeCleanupCore

struct WorkspaceBudgetMeter: View {
    let projection: WorkspaceBudgetProjection
    let provider: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let budget = StorageFormat.preciseBytes(projection.budget)
            Text(AppStrings.projectBundleSummary(provider, used: StorageFormat.preciseBytes(projection.measured)))
                .font(.subheadline).foregroundStyle(.secondary)
            if let remaining = projection.remaining, let balance = projection.balance {
                Canvas { context, size in
                    let width = size.width
                    let rail = CGRect(x: 0, y: 3, width: width, height: size.height - 6)
                    let full = width * projection.fraction(projection.measured)
                    let left = width * projection.fraction(remaining)
                    var track = context
                    track.clip(to: Path(roundedRect: rail, cornerRadius: rail.height / 2))
                    track.fill(Path(rail), with: .style(.quaternary))
                    track.fill(Path(CGRect(x: 0, y: rail.minY, width: full, height: rail.height)), with: .color(.accentColor.opacity(0.25)))
                    track.fill(Path(CGRect(x: 0, y: rail.minY, width: left, height: rail.height)), with: .color(.accentColor))
                    if full > left {
                        track.clip(to: Path(CGRect(x: left, y: rail.minY, width: full-left, height: rail.height)))
                        WorkspaceBudgetSwatch.stripe(
                            CGRect(x: left, y: rail.minY, width: full - left, height: rail.height), in: track
                        )
                    }
                    let marker = max(0, min(width - 2, width * projection.fraction(projection.budget) - 1))
                    context.fill(Path(CGRect(x: marker, y: 0, width: 2, height: size.height)), with: .color(.primary))
                }
                .frame(height: 16)
                .flipsForRightToLeftLayoutDirection(true)
                .accessibilityHidden(true)
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    WorkspaceBudgetSwatch(mark: .remaining, title: AppStrings.budgetLegendStays)
                    WorkspaceBudgetSwatch(mark: .selected,
                                          title: AppStrings.budgetLegendSelection(StorageFormat.preciseBytes(projection.selected)))
                    WorkspaceBudgetSwatch(mark: .limit, title: AppStrings.budgetLegendLimit(budget))
                }
                Text(AppStrings.projectedWorkspace(StorageFormat.preciseBytes(remaining), balance: balance))
                    .font(.headline).monospacedDigit()
            } else {
                Text(AppStrings.budgetLegendLimit(budget)).font(.subheadline).foregroundStyle(.secondary)
                Text(AppStrings.inconsistentBundleEstimate).font(.headline)
            }
            Text(AppStrings.previewTrashFootnote).font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct WorkspaceBudgetSwatch: View {
    enum Mark { case remaining, selected, limit }
    let mark: Mark
    let title: String

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Canvas { context, size in
                let rect = CGRect(origin: .zero, size: size)
                switch mark {
                case .remaining:
                    context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(.accentColor))
                case .selected:
                    var clipped = context
                    let swatch = Path(roundedRect: rect, cornerRadius: 2)
                    clipped.clip(to: swatch)
                    clipped.fill(swatch, with: .color(.accentColor.opacity(0.25)))
                    Self.stripe(rect, in: clipped)
                case .limit:
                    context.fill(Path(CGRect(x: rect.midX - 1, y: 0, width: 2, height: rect.height)), with: .color(.primary))
                }
            }
            .frame(width: 14, height: 10)
            .flipsForRightToLeftLayoutDirection(true)
            .accessibilityHidden(true)
        }
        .font(.caption)
    }

    static func stripe(_ rect: CGRect, in context: GraphicsContext) {
        var stripes = Path()
        for x in stride(from: rect.minX - rect.height, to: rect.maxX, by: 6) {
            stripes.move(to: CGPoint(x: x, y: rect.maxY))
            stripes.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
        }
        context.stroke(stripes, with: .color(.primary.opacity(0.55)), lineWidth: 1)
    }
}
