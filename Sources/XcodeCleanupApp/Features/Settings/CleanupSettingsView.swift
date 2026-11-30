//
//  CleanupSettingsView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import AppKit
import ServiceManagement
import SwiftUI

struct CleanupSettingsView: View {
    @Bindable var model: CleanupModel

    var body: some View {
        Group {
            if model.savedPreferencesUnreadable {
                SavedSettingsRecoveryView(model: model)
            } else {
                settingsTabs
            }
        }
        .padding(16)
        .frame(width: 620, height: 610)
        .task { await model.refreshSystemSettings() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refreshSystemSettings() }
        }
    }

    private var settingsTabs: some View {
        TabView(selection: $model.settingsTab) {
            general
                .tabItem { Label(AppStrings.generalSettings, systemImage: "gearshape") }
                .tag(0)
            retention
                .tabItem { Label(AppStrings.retentionSettings, systemImage: "shippingbox") }
                .tag(1)
            ProjectBudgetSettingsView(model: model)
                .tabItem { Label(AppStrings.projectBudgets, systemImage: "folder.badge.gearshape") }
                .tag(2)
            exclusions
                .tabItem { Label(AppStrings.exclusionsSettings, systemImage: "hand.raised") }
                .tag(3)
            NotificationSettingsView(model: model)
                .tabItem { Label(AppStrings.notificationsTab, systemImage: "bell") }
                .tag(4)
            Form {
                XcodeLocationsSection(derived: $model.preferences.customDerivedDataRoot,
                                      archives: $model.preferences.customArchivesRoot)
                Section { Button(AppStrings.scanNow, action: model.scan) }
            }
            .formStyle(.grouped)
            .disabled(model.isWorking || model.isPresentingPrompt)
            .tabItem { Label(AppStrings.xcodeSettingsTab, systemImage: "hammer") }
            .tag(5)
        }
    }

    private var general: some View {
        Form {
            Section(AppStrings.appearanceSettings) {
                Toggle(AppStrings.showSpaceInMenu, isOn: $model.preferences.showMenuBarSpace)
                Toggle(AppStrings.launchAtLogin, isOn: Binding(
                    get: { model.loginEnabled }, set: model.setLoginEnabled
                ))
                .disabled(model.isUpdatingSystemSettings)
                if model.loginNeedsApproval {
                    Text(AppStrings.loginApproval).font(.caption)
                    Button(AppStrings.openLoginSettings) { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            Section(AppStrings.scheduledChecks) {
                Toggle(AppStrings.enableChecks, isOn: $model.preferences.scheduledChecksEnabled)
                Picker(AppStrings.checkInterval, selection: $model.preferences.checkIntervalHours) {
                    ForEach([1, 2, 4, 8, 24], id: \.self) { Text(AppStrings.hours($0)).tag($0) }
                }
                .disabled(!model.preferences.scheduledChecksEnabled)
                Text(AppStrings.scheduledDetail).font(.caption).foregroundStyle(.secondary)
                ScheduleStatusView(model: model)
                Text(AppStrings.scheduledRetryNote).font(.caption).foregroundStyle(.secondary)
            }
            Section(AppStrings.notificationsSettings) {
                Toggle(AppStrings.enableNotifications, isOn: Binding(
                    get: { model.preferences.notificationsEnabled }, set: model.setNotificationsEnabled
                ))
                .disabled(model.isUpdatingSystemSettings)
                Button(AppStrings.notificationPreferences) { model.settingsTab = 4 }
                Picker(AppStrings.lowSpaceThreshold, selection: $model.preferences.lowSpaceThresholdGB) {
                    ForEach([10, 20, 30, 50, 100], id: \.self) { Text(AppStrings.thresholdGB($0)).tag($0) }
                }
                Picker(AppStrings.independentCooldowns, selection: $model.preferences.notificationCooldownHours) {
                    ForEach([1, 6, 12, 24], id: \.self) { Text(AppStrings.hours($0)).tag($0) }
                }
                if model.preferences.notificationsEnabled && !model.notificationsAuthorized {
                    Text(AppStrings.notificationsRevoked).font(.caption)
                }
                Button(AppStrings.openNotificationSettings) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            if let message = model.settingsMessage {
                Section { Label(message, systemImage: "exclamationmark.triangle").font(.caption) }
            }
        }
        .formStyle(.grouped)
    }

    private var retention: some View {
        Form {
            Section(AppStrings.retentionSettings) {
                Picker(AppStrings.keepLatestBundles, selection: $model.preferences.keepLatestTestBundles) {
                    ForEach([0, 1, 2, 3, 5, 10], id: \.self) { Text(AppStrings.bundles($0)).tag($0) }
                }
                Picker(AppStrings.minimumBundleAge, selection: $model.preferences.minimumTestBundleAgeHours) {
                    ForEach([1, 6, 24, 72, 168], id: \.self) { Text(AppStrings.hours($0)).tag($0) }
                }
                Text(AppStrings.retentionDetail).foregroundStyle(.secondary)
            }
            Section {
                Text(AppStrings.retentionApplyNote).font(.caption)
                Button(AppStrings.scanNow, action: model.scan)
            }
        }
        .formStyle(.grouped)
        .disabled(model.isWorking || model.isPresentingPrompt)
    }

    private var exclusions: some View {
        Form {
            Section {
                Text(AppStrings.exclusionsDetail).foregroundStyle(.secondary)
                Button(AppStrings.addExcludedFolder, action: model.chooseExcludedFolder)
            }
            Section(AppStrings.exclusionsSettings) {
                if model.preferences.excludedPaths.isEmpty {
                    Text(AppStrings.noExclusions).foregroundStyle(.secondary)
                }
                ForEach(model.preferences.excludedPaths, id: \.self) { path in
                    HStack {
                        Text(path).font(.callout).textSelection(.enabled)
                        Spacer()
                        Button {
                            model.preferences.excludedPaths.removeAll { $0 == path }
                        } label: { Image(systemName: "minus.circle") }
                        .accessibilityLabel(AppStrings.removeExclusionLabel(path))
                        .help(AppStrings.removeExclusion)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .disabled(model.isWorking || model.isPresentingPrompt)
    }
}
