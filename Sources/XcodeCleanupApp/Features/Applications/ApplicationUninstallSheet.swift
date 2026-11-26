//  ApplicationUninstallSheet.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import SwiftUI
import XcodeCleanupCore

struct ApplicationUninstallSheet: View {
    let request: ReviewedApplication
    let model: CleanupModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(AppStrings.uninstallTitle(request.bundle.name), systemImage: "trash")
                .font(.title2.bold())
            Text(AppStrings.appUninstallExplanation).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            DetailLine(title: AppStrings.path, value: request.bundle.path)
                            DetailLine(title: AppStrings.appBundleID, value: request.bundle.bundleIdentifier)
                            DetailLine(title: AppStrings.appBundleSize, value: StorageFormat.preciseBytes(request.bundle.bytes))
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ApplicationLeftoverChecklist(items: request.bundle.leftovers, incomplete: request.bundle.leftoverScanIncomplete,
                                                 selected: $selected)
                }.padding(2)
            }
            Divider()
            Text(AppStrings.appTrashSpace).font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(AppStrings.cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(AppStrings.appLeftoverAction(selected.count), role: .destructive) {
                    let selectionAtClick = selected
                    Task { await model.confirmUninstall(request, selectedLeftoverIDs: selectionAtClick) }
                }
            }
        }.padding(22).frame(width: 580, height: request.bundle.leftovers.isEmpty ? 420 : 550)
    }
}
