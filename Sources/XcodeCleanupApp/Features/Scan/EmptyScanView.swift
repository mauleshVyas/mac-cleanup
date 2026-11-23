//  EmptyScanView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import SwiftUI
import XcodeCleanupCore

struct EmptyScanView: View {
    let scan: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(AppStrings.noAuditTitle, systemImage: "internaldrive")
        } description: {
            Text(AppStrings.noAuditMessage)
        } actions: {
            Button(AppStrings.scanNow, action: scan)
                .buttonStyle(.borderedProminent)
        }
    }
}
