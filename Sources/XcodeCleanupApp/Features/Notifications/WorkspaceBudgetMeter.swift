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
            Text(AppStrings.projectBundleSummary(provider, used: StorageFormat.bytes(projection.measured),
                                                 budget: StorageFormat.bytes(projection.budget)))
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
                        var stripes = Path()
                        for x in stride(from: left - rail.height, to: full, by: 6) {
                            stripes.move(to: CGPoint(x: x, y: rail.maxY))
                            stripes.addLine(to: CGPoint(x: x + rail.height, y: rail.minY))
                        }
                        track.stroke(stripes, with: .color(.primary.opacity(0.55)), lineWidth: 1)
                    }
                    let marker = min(max(0, width - 2), width * projection.fraction(projection.budget))
                    context.fill(Path(CGRect(x: marker, y: 0, width: 2, height: size.height)), with: .color(.primary))
                }
                .frame(height: 16)
                .flipsForRightToLeftLayoutDirection(true)
                .accessibilityHidden(true)
                Text(AppStrings.projectedWorkspace(StorageFormat.bytes(remaining), balance: balance))
                    .font(.headline).monospacedDigit()
            } else {
                Text(AppStrings.inconsistentBundleEstimate).font(.headline)
            }
            Text(AppStrings.previewTrashFootnote).font(.caption).foregroundStyle(.secondary)
        }
    }
}
