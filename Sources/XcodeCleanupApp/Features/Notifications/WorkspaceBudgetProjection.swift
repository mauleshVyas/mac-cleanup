//
//  WorkspaceBudgetProjection.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.
//

/// A preview of the test-products directory, not available volume capacity.
struct WorkspaceBudgetProjection {
    enum Balance: Equatable { case under(UInt64), atBudget, over(UInt64) }
    let measured: UInt64
    let budget: UInt64
    let selected: UInt64

    var remaining: UInt64? { selected <= measured ? measured - selected : nil }
    var balance: Balance? {
        guard let remaining else { return nil }
        if remaining > budget { return .over(remaining - budget) }
        return remaining == budget ? .atBudget : .under(budget - remaining)
    }
    func fraction(_ bytes: UInt64) -> Double {
        let scale = max(measured, budget, 1)
        return Double(min(bytes, scale)) / Double(scale)
    }
}
