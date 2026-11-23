//
//  SavedSettingsRecoveryView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.
//

import SwiftUI

struct SavedSettingsRecoveryView: View {
    let model: CleanupModel
    @State private var confirmingReset = false
    @State private var retryFailed = false

    var body: some View {
        ContentUnavailableView {
            Label(AppStrings.preferencesUnavailable, systemImage: "exclamationmark.triangle")
        } description: {
            Text(retryFailed ? AppStrings.preferencesRetryFailed : AppStrings.preferencesRecoveryDetail)
        } actions: {
            Button(AppStrings.retrySettings) {
                model.retrySavedPreferences()
                retryFailed = model.savedPreferencesUnreadable
            }
            Button(AppStrings.resetSettings) { confirmingReset = true }
        }
        .alert(AppStrings.confirmSettingsReset, isPresented: $confirmingReset) {
            Button(AppStrings.cancel, role: .cancel) { }
            Button(AppStrings.resetSettings, role: .destructive, action: model.resetUnreadablePreferences)
        } message: {
            Text(AppStrings.settingsResetDetail)
        }
    }
}
