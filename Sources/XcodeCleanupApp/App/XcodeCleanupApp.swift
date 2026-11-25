import AppKit
import SwiftUI
import UserNotifications
import XcodeCleanupCore

private final class CleanupAppDelegate: NSObject, NSApplicationDelegate, ObservableObject, UNUserNotificationCenterDelegate {
    struct OpenRequest: Equatable { let id = UUID(); let route: BudgetAlertRoute }
    @Published var openRequest: OpenRequest?

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([BudgetAlertRoute.notificationCategory])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        // A budget crossing may be reported by a manual scan while the app is frontmost.
        notification.request.content.categoryIdentifier == BudgetAlertRoute.category ? [.banner, .list] : []
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard let route = BudgetAlertRoute(content: response.notification.request.content,
                                         action: response.actionIdentifier) else { return }
        await MainActor.run { openRequest = OpenRequest(route: route) }
    }

    #if DEBUG
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Exercise the cold-launch scene handoff without requesting permission or sending a real alert.
        if ProcessInfo.processInfo.environment["MAC_CLEANUP_QA_RESULT"] == "budget-alert" {
            if ProcessInfo.processInfo.environment["MAC_CLEANUP_QA_BANNER"] == "1" {
                Task { await BudgetReviewFixture.sendSystemAlertIfRequested() }
            } else {
                rehearseBudgetAlert()
            }
        }
    }

    func rehearseBudgetAlert() {
        let content = UNMutableNotificationContent()
        BudgetAlertRoute(BudgetReviewFixture.id)?.attach(to: content)
        if let route = BudgetAlertRoute(content: content, action: BudgetAlertRoute.reviewAction) {
            openRequest = OpenRequest(route: route)
        }
    }
    #endif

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
    @Environment(\.openWindow) private var openWindow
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
        .onChange(of: appDelegate.openRequest, initial: true) {
            guard let request = appDelegate.openRequest else { return }
            appDelegate.openRequest = nil
            model.openBudgetAlert(request.route)
            openWindow(id: windowID)
            NSApp.activate()
        }
        .commands {
            CommandGroup(after: .appInfo) {
                #if DEBUG
                if ProcessInfo.processInfo.environment["MAC_CLEANUP_QA_RESULT"] == "budget-alert" {
                    Button(AppStrings.reviewTestBundles) { appDelegate.rehearseBudgetAlert() }
                }
                #endif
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
        .menuBarExtraStyle(.window)

        Settings { CleanupSettingsView(model: model) }
    }
}
