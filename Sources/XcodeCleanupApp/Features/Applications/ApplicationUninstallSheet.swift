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

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(AppStrings.uninstallTitle(request.bundle.name), systemImage: "trash")
                .font(.title2.bold())
            Text(AppStrings.appUninstallExplanation).fixedSize(horizontal: false, vertical: true)
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    DetailLine(title: AppStrings.path, value: request.bundle.path)
                    DetailLine(title: AppStrings.appBundleID, value: request.bundle.bundleIdentifier)
                    DetailLine(title: AppStrings.appBundleSize, value: StorageFormat.preciseBytes(request.bundle.bytes))
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(AppStrings.appTrashSpace).font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(AppStrings.cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(AppStrings.appUninstallConfirm, role: .destructive) {
                    Task { await model.confirmUninstall(request) }
                }
            }
        }.padding(24).frame(width: 510)
    }
}
