//  CleanupModel+SystemSettings.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import ServiceManagement
import UserNotifications

extension CleanupModel {
    func refreshSystemSettings() async {
        loginEnabled = SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval
        loginNeedsApproval = SMAppService.mainApp.status == .requiresApproval
        notificationsAuthorized = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized
    }

    func setLoginEnabled(_ enabled: Bool) {
        guard !isUpdatingSystemSettings else { return }
        isUpdatingSystemSettings = true
        settingsMessage = nil
        Task {
            defer { isUpdatingSystemSettings = false }
            do {
                if enabled { try SMAppService.mainApp.register() }
                else { try await SMAppService.mainApp.unregister() }
            } catch { settingsMessage = AppStrings.loginFailed(error.localizedDescription) }
            await refreshSystemSettings()
        }
    }

    func setNotificationsEnabled(_ enabled: Bool) {
        guard !isUpdatingSystemSettings else { return }
        settingsMessage = nil
        if !enabled {
            preferences.notificationsEnabled = false
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
            return
        }
        isUpdatingSystemSettings = true
        Task {
            defer { isUpdatingSystemSettings = false }
            do {
                let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                preferences.notificationsEnabled = granted
                if !granted { settingsMessage = AppStrings.notificationsDenied }
            } catch { settingsMessage = AppStrings.notificationFailed(error.localizedDescription) }
            await refreshSystemSettings()
        }
    }
}
