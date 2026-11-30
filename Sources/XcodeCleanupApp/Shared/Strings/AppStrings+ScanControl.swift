//
//  AppStrings+ScanControl.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//
import Foundation
import XcodeCleanupCore

extension AppStrings {
    static let xcodeLocations = "Custom Xcode locations"
    static let xcodeSettingsTab = "Xcode"
    static let reviewProjectDerivedData = "Review Project DerivedData…"
    static let derivedLocation = "DerivedData folder"
    static let archiveLocation = "Archives folder"
    static let chooseLocation = "Choose…"
    static let clearLocation = "Remove"
    static func chooseXcodeLocation(_ kind: String) -> String { "Choose custom \(kind)" }
    static func clearXcodeLocation(_ kind: String) -> String { "Stop scanning custom \(kind)" }
    static let xcodeLocationHint = "Choose dedicated folders from Xcode’s Locations settings. The standard folders are still scanned. Removing a location only stops scanning it. Scan again to update the results."
    static let scanGuidance = "Scan Guidance"
    static let scanGuidanceDetail = "Understand protected items and incomplete measurements. Checking a condition again never grants cleanup permission."
    static let cancelScan = "Cancel Scan"
    static let scanCancelling = "Stopping the read-only scan…"
    static let scanCancelled = "Scan cancelled. No files were changed."
    static let previousResults = "Showing the previous scan. Cleanup stays disabled until a fresh full scan completes."
    static let freshScanRequired = "Run a fresh full scan before reviewing cleanup. Previous results are for inspection only."
    static let checkAgain = "Check Again"
    static let recheckComplete = "Condition check complete. Run a full scan before cleanup."
    static let recheckStillBlocked = "This condition is still reported. See the guidance below. A fresh full scan is required before cleanup."
    static let recheckNoLongerReported = "This condition is no longer reported by the scoped check. This does not mean the files are safe to delete. Run a fresh full scan."
    static let guidanceEmpty = "No blocked conditions were reported by this scan. Protected personal data still stays protected."
    static let viewProjectRules = "View Project Rules"
    static let viewExclusions = "View Exclusions"
    static let openAccessSettings = "Open Full Disk Access Settings"
    static let permissionGuidance = "Full Disk Access may help with restricted folders; it will not fix timeouts or make protected data eligible for cleanup. Grant access yourself only if you choose."
    static let notificationTypes = "Alert Types"
    static let lowSpaceAlerts = "Low-space warnings"
    static let cleanupAlerts = "Cleanup opportunity suggestions"
    static let budgetAlerts = "Project budget crossings"
    static let minimumSuggestion = "Suggest cleanup only above"
    static let independentCooldowns = "Wait between alerts of the same type"
    static let alertRules = "Low-space warnings and cleanup suggestions have independent cooldowns. Budget alerts fire only after two comparable scans show a project crossing its configured budget."
    static let quietHours = "Quiet Hours"
    static let quietHoursEnabled = "Quiet hours for suggestions and budget alerts"
    static let quietStart = "From"
    static let quietEnd = "Until"
    static let quietHoursDetail = "Uses this Mac’s local time. Low-space warnings still appear during quiet hours. Matching start and end times disable the quiet interval."
    static let previewNotifications = "Preview Alerts Due Now"
    static let previewOnly = "Preview only—nothing was sent. Actual delivery also requires macOS notification permission."
    static let noNotificationDue = "No alert is due with the current readings, settings, and cooldowns. Nothing was sent."
    static let budgetAlertTitle = "A project crossed its storage budget"
    static let notificationsMaster = "Enable storage notifications"
    static let notificationsTab = "Notifications"
    static let notificationPreferences = "Configure Alert Types and Quiet Hours…"
    static let routineAlertsDetail = "Suggestions use complete scheduled scans only. Budget alerts are off by default and never delete files."

    static func recheckFailed(_ message: String) -> String { "The condition could not be checked. Cleanup remains disabled. \(message)" }
    static func elapsedScan(_ seconds: Int) -> String { "Elapsed: \(max(0, seconds)) seconds" }
    static func scanStage(_ stage: ScanStage) -> String {
        switch stage {
        case .preparing: "Preparing the read-only scan…"
        case .activity: "Checking active apps and developer tools…"
        case .caches: "Checking caches, logs, and installers…"
        case .storage: "Inspecting storage locations…"
        case .xcode: "Checking Xcode build data…"
        case .simulators: "Checking simulators and developer components…"
        case .bundles: "Checking completed test bundles…"
        case .codex: "Checking Codex storage…"
        case .measurements: "Measuring storage changes…"
        case .finishing: "Finishing the scan report…"
        }
    }
    static func blockerTitle(_ kind: String) -> String {
        switch kind {
        case "activity": "App active or activity unverified"
        case "open-log": "Log in use or usage unverified"
        case "open-path": "Location in use or usage unverified"
        case "retained": "Newest bundles retained"
        case "recent": "Bundles are too recent"
        case "incomplete": "Completion not verified"
        case "excluded": "Protected by an exclusion"
        case "measurement": "Size could not be measured"
        default: "Protected condition"
        }
    }
    static func hourOfDay(_ hour: Int) -> String { String(format: "%02d:00", hour) }
    static func gibibytes(_ value: Int) -> String { "\(value) GiB" }
    static func notificationTitle(_ kind: CleanupNotificationKind) -> String {
        switch kind {
        case .criticalSpace: criticalSpaceTitle
        case .lowSpace: lowSpaceTitle
        case .cleanupOpportunity: cleanupSuggestionTitle
        case .workspaceBudget: budgetAlertTitle
        }
    }
    static func notificationBody(_ decision: CleanupNotificationDecision) -> String {
        switch decision.kind {
        case .criticalSpace: criticalScanPrompt
        case .lowSpace: lowSpaceMessage(menuFreeSpace(StorageFormat.bytes(decision.bytes)))
        case .cleanupOpportunity: cleanupSuggestionMessage(StorageFormat.bytes(decision.bytes))
        case .workspaceBudget:
            "\(decision.workspaceName ?? projectBudgets): \(StorageFormat.bytes(decision.bytes)) measured against a \(StorageFormat.bytes(decision.thresholdBytes)) budget. Open to review eligible and kept test bundles."
        }
    }
}
