//  ApplicationUninstallReceiptView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import SwiftUI

struct ApplicationUninstallReceiptView: View {
    let receipt: AppUninstallReceipt

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(receipt.summary, systemImage: receipt.outcome.keptLeftoverPaths.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
            if !receipt.outcome.movedLeftoverPaths.isEmpty || !receipt.outcome.keptLeftoverPaths.isEmpty {
                DisclosureGroup(AppStrings.appUninstallDetails) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(receipt.outcome.movedLeftoverPaths, id: \.self) { path in
                            DetailLine(title: AppStrings.appFileMoved, value: path)
                        }
                        ForEach(receipt.outcome.keptLeftoverPaths, id: \.self) { path in
                            DetailLine(title: AppStrings.appFileNotMoved, value: path)
                        }
                        if !receipt.outcome.keptLeftoverPaths.isEmpty {
                            Text(AppStrings.appFilesSkippedDetail).font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.font(.callout).padding(.horizontal, 20).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
