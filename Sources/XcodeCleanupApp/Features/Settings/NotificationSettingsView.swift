//
//  NotificationSettingsView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//
import SwiftUI

struct NotificationSettingsView: View {
    @Bindable var model: CleanupModel
    var body: some View {
        Form {
            if !model.readyWatches.entries.isEmpty {
                Section(AppStrings.watchedItems) {
                    ForEach(model.readyWatches.entries) { entry in
                        LabeledContent {
                            Button(AppStrings.stopWatching) { model.readyWatches.remove(entry.id) }
                                .accessibilityLabel(AppStrings.watchAction(AppStrings.stopWatching, label: entry.label))
                        } label: {
                            Text(entry.label)
                            Text(entry.watch.path).textSelection(.enabled)
                            Text(entry.sent ? AppStrings.alreadyNotified : AppStrings.waitingForIdle)
                        }
                    }
                    Text(AppStrings.watchDetail).font(.caption)
                    if !model.preferences.notificationsEnabled || !model.preferences.scheduledChecksEnabled || !model.notificationsAuthorized {
                        Text(AppStrings.watchPaused).font(.caption)
                    }
                }
            }
            Section(AppStrings.notificationTypes) {
                Toggle(AppStrings.notificationsMaster, isOn: Binding(
                    get: { model.preferences.notificationsEnabled }, set: model.setNotificationsEnabled))
                    .disabled(model.isUpdatingSystemSettings)
                Toggle(AppStrings.lowSpaceAlerts, isOn: $model.preferences.lowSpaceAlertsEnabled)
                Text(AppStrings.criticalAlertSettings).font(.caption).foregroundStyle(.secondary)
                Toggle(AppStrings.cleanupAlerts, isOn: $model.preferences.cleanupAlertsEnabled)
                Toggle(AppStrings.budgetAlerts, isOn: $model.preferences.budgetAlertsEnabled)
                Text(AppStrings.routineAlertsDetail).font(.caption).foregroundStyle(.secondary)
                if model.preferences.notificationsEnabled && !model.notificationsAuthorized {
                    Text(AppStrings.notificationsRevoked).font(.caption)
                }
            }
            Section(AppStrings.notificationsSettings) {
                Picker(AppStrings.lowSpaceThreshold, selection: $model.preferences.lowSpaceThresholdGB) {
                    ForEach([10, 20, 30, 50, 100], id: \.self) { Text(AppStrings.thresholdGB($0)).tag($0) }
                }
                Picker(AppStrings.minimumSuggestion, selection: $model.preferences.minimumCleanupSuggestionGB) {
                    ForEach([1, 2, 5, 10, 20, 50], id: \.self) { Text(AppStrings.gibibytes($0)).tag($0) }
                }
                Picker(AppStrings.independentCooldowns, selection: $model.preferences.notificationCooldownHours) {
                    ForEach([1, 6, 12, 24], id: \.self) { Text(AppStrings.hours($0)).tag($0) }
                }
                Text(AppStrings.alertRules).font(.caption).foregroundStyle(.secondary)
            }
            Section(AppStrings.quietHours) {
                Toggle(AppStrings.quietHoursEnabled, isOn: $model.preferences.quietHoursEnabled)
                HStack {
                    Picker(AppStrings.quietStart, selection: $model.preferences.quietHoursStartHour) {
                        ForEach(0..<24, id: \.self) { Text(AppStrings.hourOfDay($0)).tag($0) }
                    }
                    Picker(AppStrings.quietEnd, selection: $model.preferences.quietHoursEndHour) {
                        ForEach(0..<24, id: \.self) { Text(AppStrings.hourOfDay($0)).tag($0) }
                    }
                }
                .disabled(!model.preferences.quietHoursEnabled)
                Text(AppStrings.quietHoursDetail).font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button(AppStrings.previewNotifications, action: model.previewNotifications)
                if let preview = model.notificationPreview { Text(preview).font(.callout).textSelection(.enabled) }
            }
        }
        .formStyle(.grouped)
    }
}
