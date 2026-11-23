import AppKit
import Foundation
import Observation
import SwiftUI
import XcodeCleanupCore

/// Reads capacity only; polling never starts an audit.
@MainActor
@Observable
final class MenuBarStorage {
    private(set) var freeBytes: UInt64?
    private(set) var totalBytes: UInt64?
    private(set) var updatedAt: Date?
    private let capacityReader: (() -> (UInt64?, UInt64?))?

    init(capacityReader: (() -> (UInt64?, UInt64?))? = nil) {
        self.capacityReader = capacityReader
        refresh()
    }

    var freeSpaceText: String? {
        freeBytes.map { AppStrings.menuFreeSpace(StorageFormat.bytes($0)) }
    }

    func refresh() {
        if let capacityReader {
            (freeBytes, totalBytes) = capacityReader()
            updatedAt = freeBytes == nil ? nil : .now
            return
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let values = try? FileManager.default.attributesOfFileSystem(forPath: home.path)
        freeBytes = (values?[.systemFreeSize] as? NSNumber)?.uint64Value
        totalBytes = (values?[.systemSize] as? NSNumber)?.uint64Value
        updatedAt = freeBytes == nil ? nil : .now
    }
}

struct StorageStatusMenu: View {
    let model: CleanupModel
    let storage: MenuBarStorage
    let windowID: String

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(storage.freeSpaceText ?? AppStrings.menuStorageUnavailable)
        if model.isWorking {
            Text(model.statusMessage)
            if model.isScanning {
                Button(AppStrings.cancelScan, action: model.cancelScan)
                    .disabled(model.scanLifecycle.isCancelling)
            }
        } else if model.auditSession != nil {
            if model.isDiscoveryCurrent { Text(AppStrings.menuSafeEstimate(StorageFormat.bytes(model.recommendedBytes))) }
            else { Text(AppStrings.freshScanRequired) }
            Text(model.scanTimestampText)
        } else {
            Text(AppStrings.menuNoScan)
        }

        Divider()

        Text(model.scheduleStatusText)
        if model.preferences.scheduledChecksEnabled {
            Text(AppStrings.nextCheckSummary(model.schedule.nextEligibleCheck))
            Button(model.isSchedulePaused ? AppStrings.scheduleResume : AppStrings.schedulePause,
                   action: model.toggleSchedulePause)
        }
        Button(AppStrings.whatGrew) {
            model.destination = .growth
            showAppWindow()
        }
        .disabled(model.isPresentingPrompt)

        Divider()

        QuickCleanupButton(model: model, windowID: windowID)
        Button(AppStrings.menuOpenApp, action: showAppWindow)
        Button(AppStrings.menuStagedItems(model.stagedItems.count)) {
            model.destination = .staged
            showAppWindow()
        }
        .disabled(model.isPresentingPrompt)

        SettingsLink { Text(AppStrings.settings) }

        Divider()

        Button(AppStrings.menuQuit) { NSApp.terminate(nil) }
    }

    private func showAppWindow() {
        openWindow(id: windowID)
        NSApp.activate()
    }
}

struct QuickCleanupButton: View {
    let model: CleanupModel
    let windowID: String

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(AppStrings.quickCleanupAction) {
            model.requestQuickCleanup()
            openWindow(id: windowID)
            NSApp.activate()
        }
        .disabled(!model.canStartQuickCleanup)
    }
}
