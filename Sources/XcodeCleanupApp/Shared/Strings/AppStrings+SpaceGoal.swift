//  AppStrings+SpaceGoal.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

extension AppStrings {
    static let goalTitle = "Plan for a free-space target"
    static let goalField = "Desired total free space (GiB)"
    static let goalUnknown = "Available space couldn’t be measured."
    static let goalVolumeUnknown = "The home volume couldn’t be identified. No cleanup is suggested."
    static let goalTooLarge = "This target is larger than the volume."
    static let goalMet = "You already have enough available space. No cleanup is needed."
    static let goalInvalid = "Enter a positive whole number of GiB."
    static let goalNoSuggestions = "No verified, rebuildable items on this volume qualify."
    static let goalChanged = "Available space or the plan changed. Review the updated estimate."
    static let goalReview = "Review Suggested Items…"
    static let goalNote = "The plan favors items that cost less to rebuild. Moving them to Trash does not free space; even after permanent deletion, the measured gain may differ."
    static func goalShortfall(_ size: String) -> String { "Additional available space needed: \(size)." }
    static func goalEstimate(_ count: Int, _ size: String) -> String { "\(resultsCount(count)) suggested · \(size) at last scan." }
    static func goalInsufficient(_ size: String) -> String { "Even at the estimated size, this plan falls short by \(size)." }
}
