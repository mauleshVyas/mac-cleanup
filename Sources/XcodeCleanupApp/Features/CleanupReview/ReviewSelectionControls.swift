//  ReviewSelectionControls.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 30/11/2026.

import SwiftUI
import XcodeCleanupCore

/// The exclusions live only for the lifetime of this sheet, not in the main window selection.
struct ReviewSelectionControls<Item: Identifiable>: View where Item.ID == String {
    let items: [Item]
    let size: KeyPath<Item, UInt64>
    @Binding var uncheckedIDs: Set<String>

    var body: some View {
        let checked = items.filter { !uncheckedIDs.contains($0.id) }
        let bytes = checked.reduce(UInt64.zero) { total, item in
            let sum = total.addingReportingOverflow(item[keyPath: size])
            return sum.overflow ? UInt64.max : sum.partialValue
        }
        HStack {
            Text(AppStrings.StagedActions.summary(count: checked.count, size: StorageFormat.bytes(bytes)))
                .font(.headline).monospacedDigit()
            Spacer()
            if items.count > 1 {
                Button(AppStrings.selectAll) { uncheckedIDs.removeAll() }
                    .disabled(checked.count == items.count)
                Button(AppStrings.deselectAll) { uncheckedIDs = Set(items.map(\.id)) }
                    .disabled(checked.isEmpty)
            }
        }
    }
}

struct ReviewItemCheckbox: View {
    let label: String
    let id: String
    @Binding var uncheckedIDs: Set<String>

    var body: some View {
        Toggle(label, isOn: Binding(get: { !uncheckedIDs.contains(id) }, set: { on in
            if on { uncheckedIDs.remove(id) } else { uncheckedIDs.insert(id) }
        }))
        .toggleStyle(.checkbox)
        .font(.headline)
    }
}
