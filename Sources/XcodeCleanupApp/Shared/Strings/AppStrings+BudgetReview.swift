//
//  AppStrings+BudgetReview.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.
//
extension AppStrings {
    static let reviewTestBundles = "Review Test Bundles…"
    #if DEBUG
    static let qaBudgetAlert = "Demo:QA exceeded its test budget. Open to review the fixture bundles. No real files are used."
    #endif
    static let budgetReviewTitle = "Project Test Bundles"
    static let eligibleBundleHeading = "Eligible to Move to Trash"
    static let keepingBundleHeading = "Keeping"
    static let noEligibleBundles = "No test bundles are eligible to move under this project’s current budget and retention rules."
    static let noKeptBundles = "No kept test bundles were reported."
    static let budgetUnavailable = "This alert no longer has a measured workspace with an active budget. No bundles are selected for cleanup."
    static let unverifiedBundle = "The scan could not verify that this bundle is eligible."
    static func bundleKeepingReason(_ code: String) -> String {
        switch code {
        case "incomplete": "Missing or unverified completion marker"
        case "retained": "One of the newest completed bundles kept by your rule"
        case "recent": "Younger than the minimum age in your rule"
        case "excluded": "Protected by a folder exclusion"
        case "withinBudget": "Not needed to reach the project budget"
        default: unverifiedBundle
        }
    }
    static func projectBundleSummary(_ provider: String, used: String, budget: String) -> String {
        "\(provider) · \(used) measured · \(budget) budget"
    }
    static func reviewChosenBundles(_ count: Int, _ size: String) -> String {
        count == 1 ? "Review 1 Bundle (\(size))…" : "Review \(count) Bundles (\(size))…"
    }
}
