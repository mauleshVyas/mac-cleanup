//
//  AppStrings+Insights.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//

import Foundation
import XcodeCleanupCore

extension AppStrings {
    static let workspaceGrowth = "Test bundle growth"
    static let growthWorkspace = "Workspace"
    static let growthEditRetention = "Adjust Retention…"
    static let workspaceNoReadings = "No comparable measurements for this workspace yet."
    static func workspaceChoice(_ name: String, _ provider: String) -> String { "\(name) · \(provider)" }
    static func growthBaselineAfterCleanup(_ date: String) -> String { "\(date) · First scan after cleanup" }
    static func growthSinceCleanup(_ delta: String) -> String { "Test bundle size change since the first scan after cleanup: \(delta)" }
    static func workspaceReadings(_ count: Int, increases: Int) -> String {
        "\(count) recent \(count == 1 ? "scan" : "scans") · \(increases) measured \(increases == 1 ? "increase" : "increases")"
    }
    static let whatGrew = "What Grew"
    static let growthSubtitle = "See which measured locations are growing between scans."
    static let growthScope = "Matched locations only—not a whole-disk total. Sizes may overlap physically on APFS. Missing or unreadable locations are not counted as freed space."
    static let growthFirstScan = "Baseline recorded. The next successful scan will show changes."
    static let growthNoHistory = "Run a scan to record your first storage baseline."
    static let growthNoMeasurements = "No comparable locations were measured. Run another scan after checking access permissions."
    static let growthNoMatches = "These scans have no matching measured locations. No growth or recovery can be inferred."
    static let growthNoMatchedProjects = "No matched locations are assigned to a project. Try Locations or Categories to see what changed."
    static let growthBarLegend = "Change bars share one scale. The center line means no change."
    #if DEBUG
    static let qaGrowthIncrease = "Fixture growing cache"
    static let qaGrowthDecrease = "Fixture shrinking cache"
    static let qaGrowthUnchanged = "Fixture steady cache"
    static let qaGrowthNew = "Fixture new cache"
    #endif
    static let compareWith = "Compare with"
    static let growthGrouping = "Group by"
    static let growthLocations = "Locations"
    static let growthCategories = "Categories"
    static let growthProjects = "Projects"
    static let currentSize = "Current"
    static let previousSize = "Previous"
    static let sizeChange = "Change"
    static let newBaseline = "New baseline"
    static let unknownSize = "Not measured"
    static let unchangedSize = "Unchanged"
    static let historyPrivacy = "History stays on this Mac: up to 60 successful scans. New locations need a second measurement before showing growth."
    static let scheduleLastSuccess = "Last successful scan"
    static let scheduleLastAttempt = "Last attempt"
    static let scheduleNextCheck = "Next check, when idle"
    static let scheduleNever = "Not yet recorded"
    static let schedulePause = "Pause Checks for 1 Hour"
    static let schedulePausedUntil = "Paused until"
    static let scheduleAfterOperation = "After the current operation finishes"
    static let scheduleResume = "Resume Checks"
    static let scheduleFailureDetails = "Last attempt details"
    static let scheduledRetryNote = "Busy tools or failed scans retry after five minutes. Sleep can delay checks; selections and review sheets are never interrupted."
    static let projectBudgets = "Project Budgets"
    static let searchProjects = "Search projects or providers"
    static let noMatchingProjects = "No projects match this search."
    static let invalidRulesTitle = "Saved Rules Need Attention"
    static let invalidProjectRules = "A saved project rule is invalid. Scans and new cleanup reviews are blocked. Open Settings → Project Budgets and explicitly reset the affected rules. Other preferences are preserved."
    static let projectBudgetsDetail = "Each MCP workspace can override the default bundle count and minimum age. An optional budget suggests only enough of the oldest eligible bundles to reach the target. No files are removed automatically."
    static let noProjects = "No MCP workspaces found. Run a fresh scan after creating a build or test bundle."
    static let customRules = "Custom rules"
    static let defaultRules = "Default rules"
    static let editProjectRules = "Edit Rules…"
    static let useDefaultRules = "Use Default Rules"
    static let savedProjectRules = "Saved rules for projects not in this scan"
    static let budgetEnabled = "Use a test-product size budget"
    static let budgetSize = "Target maximum size"
    static let budgetUnlimited = "No size budget"
    static let budgetSafety = "Newest retained bundles, young or incomplete artifacts, exclusions, and active tools always take priority. A budget can remain unmet when data is protected."
    static let projectRulesTitle = "Project Test-Bundle Rules"
    static let saveProjectRules = "Save Rules"
    static let budgetScanStale = "Rules changed. Rescan to update usage and eligible suggestions."
    static let budgetUnreachable = "The target cannot be reached with the currently eligible suggestions. Protected data stays untouched."
    static let budgetMet = "Within the size budget."
    static let budgetCanMeet = "Eligible suggestions can reach the target after approval."

    static func date(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .shortened) ?? scheduleNever
    }
    static func nextCheckSummary(_ value: Date) -> String { "Next check: \(date(value))" }
    static func historyDate(_ value: Date) -> String {
        value.formatted(.dateTime.month(.abbreviated).day().hour().minute().second())
    }
    static func growthDates(current: Date, baseline: Date) -> String {
        "Comparing \(historyDate(baseline)) → \(historyDate(current))"
    }
    static func growthCoverage(matched: Int, new: Int, missing: Int) -> String {
        "\(matched) matched locations · \(new) new baselines · \(missing) previously seen locations not comparable now"
    }
    static func historyLoadFailed(_ reason: String) -> String {
        "Saved storage history could not be read and will not be overwritten. Current-session comparisons still work. \(reason)"
    }
    static func historySaveFailed(_ reason: String) -> String { "Storage history could not be saved. \(reason)" }
    static func sizeDelta(_ row: StorageChange) -> String {
        guard row.previousBytes != nil else { return newBaseline }
        if row.magnitude == 0 { return unchangedSize }
        return "\(row.increased ? "+" : "−")\(StorageFormat.preciseBytes(row.magnitude))"
    }
    static func budgetGiB(_ bytes: UInt64) -> String {
        bytes % 1_073_741_824 == 0 ? "\(bytes / 1_073_741_824) GiB" : StorageFormat.bytes(bytes)
    }
    static func projectUsage(_ bytes: UInt64?) -> String { "Measured test products: \(bytes.map(StorageFormat.bytes) ?? unknownSize)" }
    static func projectRuleSummary(_ policy: ProjectRetentionPolicy) -> String {
        "Keep newest \(policy.keepLatest) · Older than \(hours(policy.minimumAgeHours)) · \(policy.maximumBytes.map(budgetGiB) ?? budgetUnlimited)"
    }
    static func budgetExcess(_ bytes: UInt64) -> String { "Over budget by \(StorageFormat.bytes(bytes))" }
    static func budgetEligible(_ bytes: UInt64) -> String { "Eligible suggestions: \(StorageFormat.bytes(bytes))" }
    static func editProjectLabel(_ name: String) -> String { "Edit test-bundle rules for \(name)" }
    static func defaultProjectLabel(_ name: String) -> String { "Use default test-bundle rules for \(name)" }
    static func scheduleStatus(_ status: ScanSchedule.Status, retrying: Bool) -> String {
        switch status {
        case .disabled: "Scheduled checks are off."
        case .paused: "Scheduled checks are paused."
        case .waiting: retrying ? "Last check deferred or failed; a retry is scheduled." : "Waiting for the next scheduled check."
        case .appActive: "Check is due. Waiting until Mac Cleanup is in the background."
        case .selection: "Check is due. Waiting for your selection to be cleared."
        case .review: "Check is due. Waiting for the open review or editor to close."
        case .working: "An operation is in progress. Scheduled checks will wait."
        case .ready: "Check is due. Verifying developer tools are idle."
        }
    }
}
