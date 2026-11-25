//
//  AppStrings+MenuPopover.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.
//

import Foundation

extension AppStrings {
    static let menuDiskSpace = "Disk space"
    static let menuGrowthTitle = "Biggest increase"
    static let menuGrowthNeedsBaseline = "Two comparable scans are needed to show growth."
    static let menuGrowthNoMatches = "No matching locations to compare."
    static let menuGrowthNoIncrease = "No measured location grew."
    static let menuScanStale = "Scan again for a current estimate."
    static let menuReviewSafe = "Review Safe Items…"
    static let menuReviewHint = "Opens an itemized review in Mac Cleanup. Nothing is moved or deleted."
    static let menuMore = "More"
    static func menuTotalSpace(_ size: String) -> String { "of \(size) total" }
    static func menuSafeEstimateValue(_ size: String) -> String { "\(size) estimated safe to clean" }
    static func menuGrowthSince(_ date: Date) -> String { "Since \(historyDate(date))" }
}
