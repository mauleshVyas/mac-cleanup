import AppKit
import SwiftUI
import XcodeCleanupCore

private final class CleanupAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard CleanupService.isMutationInProgress else { return .terminateNow }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = AppStrings.cleanupInProgressTitle
        alert.informativeText = AppStrings.cleanupInProgressMessage
        alert.addButton(withTitle: AppStrings.okay)
        alert.runModal()
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        CleanupService.terminateRunningProcesses()
        #if DEBUG
        if ProcessInfo.processInfo.environment["MAC_CLEANUP_QA_RESULT"] != nil { CleanupReportPreview.clearPreferences() }
        #endif
    }
}

@main
struct XcodeCleanupApp: App {
    @NSApplicationDelegateAdaptor(CleanupAppDelegate.self) private var appDelegate
    @State private var model: CleanupModel = {
        #if DEBUG
        if let mode = ProcessInfo.processInfo.environment["MAC_CLEANUP_QA_RESULT"] {
            do { return try CleanupReportPreview.makeModel(mode: mode) }
            catch { fatalError(AppStrings.cleanupPreviewLabel) }
        }
        #endif
        return CleanupModel()
    }()
    private let windowID = "mac-cleanup"

    var body: some Scene {
        Window(AppStrings.appName, id: windowID) {
            ContentView(model: model)
        }
        .defaultSize(width: 1_240, height: 820)
        .commands {
            CommandGroup(after: .appInfo) {
                QuickCleanupButton(model: model, windowID: windowID)
                    .keyboardShortcut("k", modifiers: [.command, .shift])

                Button(AppStrings.scanNow) {
                    model.scan()
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(model.isWorking)

                Button(AppStrings.selectSafe) {
                    model.selectRecommended()
                }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(model.recommendedBytes == 0 || model.isWorking || !model.isDiscoveryCurrent)

                Button(AppStrings.clearSelection) {
                    model.clearSelection()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(model.selectedIDs.isEmpty || model.isWorking)
            }
        }

        MenuBarExtra {
            StorageStatusMenu(model: model, storage: model.storage, windowID: windowID)
        } label: {
            HStack {
                Image(systemName: "internaldrive")
                if model.preferences.showMenuBarSpace {
                    Text(model.storage.freeSpaceText ?? AppStrings.appName)
                }
            }
            .accessibilityLabel(AppStrings.menuDiskAccessibility(
                model.storage.freeSpaceText ?? AppStrings.menuStorageUnavailable
            ))
        }
        .menuBarExtraStyle(.menu)

        Settings { CleanupSettingsView(model: model) }
    }
}
