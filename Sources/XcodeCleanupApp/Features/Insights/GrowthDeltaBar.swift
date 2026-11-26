//
//  GrowthDeltaBar.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.
//
import SwiftUI
import XcodeCleanupCore

/// One linear, symmetric scale for the rows in the current grouping.
struct GrowthDeltaScale {
    let maximum: UInt64

    init(rows: [StorageChange]) {
        maximum = rows.lazy.filter { $0.previousBytes != nil }.map(\.magnitude).max() ?? 0
    }

    /// Absence is not a zero change. Positive values grow toward the trailing edge.
    func fraction(for row: StorageChange) -> Double? {
        guard maximum > 0, row.previousBytes != nil else { return nil }
        let amount = Double(row.magnitude) / Double(maximum)
        return row.decreased ? -amount : amount
    }
}

struct GrowthDeltaBar: View {
    /// A position on the shared axis in -1...1.
    let fraction: Double

    var body: some View {
        Canvas { context, size in
            let midpoint = size.width / 2
            let edge = midpoint + fraction * midpoint
            let rail = CGRect(x: 0, y: 3, width: size.width, height: size.height - 6)
            context.fill(Path(roundedRect: rail, cornerRadius: 2), with: .style(.quaternary))
            if fraction != 0 {
                let bar = CGRect(x: min(edge, midpoint), y: rail.minY, width: abs(edge - midpoint), height: rail.height)
                context.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(.accentColor))
            }
            context.fill(Path(CGRect(x: midpoint - 0.5, y: 0, width: 1, height: size.height)), with: .color(.secondary))
        }
        .frame(height: 12)
        .flipsForRightToLeftLayoutDirection(true)
        .accessibilityHidden(true) // The signed amount is displayed next to the graphic.
    }
}
