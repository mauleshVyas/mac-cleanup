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
    static let appUninstallExplanation = "The app will move to Finder’s Trash. You can also choose related files below. Unchecked items stay on your Mac."
    static let appTrashSpace = "Moving items to Trash does not free space until you empty Trash."
    static func checkingAppFiles(_ name: String) -> String { "Checking \(name) and its related files…" }
    static let appRelatedFiles = "Optional related files"
    static let appFilesScope = "Exact bundle-ID matches in your Library’s Caches, Preferences and Application Support folders."
    static let appNoFiles = "No related files were found in the locations checked."
    static let appIncompleteFiles = "Some locations could not be verified. Only verified items can be selected."
    static let appCacheLabel = "Cache"
    static let appCacheHint = "Temporary files the app can usually rebuild."
    static let appPreferencesLabel = "Preferences"
    static let appPreferencesHint = "Removing these can reset your settings."
    static let appSupportLabel = "Application Support"
    static let appSupportHint = "May contain databases, downloads or saved work. Keep it if you’re unsure."
    static func appLeftoverAction(_ count: Int) -> String {
        switch count {
        case 0: appUninstallConfirm
        case 1: "Move App and 1 Item to Trash"
        default: "Move App and \(count) Items to Trash"
        }
    }
    static func appItemAccessibility(_ kind: String, size: String, path: String) -> String { "\(kind), \(size), \(path)" }
    static let unrelatedAppFiles = "The selection no longer matches this review. No items were moved. Review the app again."
    static let appUninstallDetails = "Selected file results"
    static let appFileMoved = "Moved to Trash"
    static let appFileNotMoved = "Move not confirmed"
    static let appFilesSkippedDetail = "A file may have changed, disappeared, been in use, or lacked permission. No move is retried automatically."
    static let appChanged = "This app no longer matches the scan. Rescan before reviewing it again."
    static let appMoveUnavailable = "Protected or unverified app — Finder inspection only."
    static func uninstalled(_ name: String) -> String { "\(name) was moved to Finder’s Trash. No related files were moved." }
    static func uninstallSummary(_ name: String, moved: Int, selected: Int) -> String {
        "\(name) was moved to Finder’s Trash. Related items moved: \(moved) of \(selected) selected."
    }
    #if DEBUG
    static let qaUninstallApp = "Example Notebook"
    #endif
}
