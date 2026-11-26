//  AppStrings+Applications.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

extension AppStrings {
    static let applicationsIntro = "Review an app to move its bundle to Trash. Applications are never selected by Quick Cleanup or Select All."
    static let appUninstall = "Uninstall…"
    static func uninstallLabel(_ name: String) -> String { "Uninstall \(name)…" }
    static func uninstallTitle(_ name: String) -> String { "Uninstall \(name)?" }
    static let appBundleID = "Bundle identifier"
    static let appBundleSize = "Bundle size at last scan"
    static let appUninstallConfirm = "Move App to Trash"
    static let appUninstallExplanation = "Only this application bundle will move to Finder’s Trash. Documents, settings, support files and separately installed helpers stay where they are. If the app has its own uninstaller, use it to remove those components."
    static let appTrashSpace = "Moving an app to Trash does not free space until you empty Trash."
    static let appChanged = "This app no longer matches the scan. Rescan before reviewing it again."
    static let appMoveUnavailable = "Protected or unverified app — Finder inspection only."
    static func uninstalled(_ name: String) -> String { "\(name) was moved to Finder’s Trash. Its documents and settings were left in place." }
    #if DEBUG
    static let qaUninstallApp = "Example Notebook"
    #endif
}
