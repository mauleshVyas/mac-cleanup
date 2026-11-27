//  CriticalSpaceAlert.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 27/11/2026.

import Foundation
import UserNotifications
import XcodeCleanupCore

/// The banner carries navigation only: never serialize a candidate or a path into a cleanup request.
struct CriticalSpaceRoute: Sendable {
    static let category = "mac-cleanup.critical-space.v1"
    static let action = "mac-cleanup.review-safe-space"

    init?(content: UNNotificationContent, action: String) {
        guard content.categoryIdentifier == Self.category, content.userInfo.isEmpty,
              [Self.action, UNNotificationDefaultActionIdentifier].contains(action) else { return nil }
    }

    static var notificationCategory: UNNotificationCategory {
        .init(identifier: category, actions: [.init(identifier: action, title: AppStrings.criticalReviewAction, options: .foreground)],
              intentIdentifiers: [], options: [])
    }
}

extension CleanupModel {
    func criticalBannerBody() -> String {
        guard canReuseRecentAudit() else { return AppStrings.criticalScanPrompt }
        let plan = freeSpacePlan(target: CleanupNotificationPolicy.criticalSpaceBytes)
        guard let first = plan.suggested.first else { return AppStrings.criticalCheckAgain }
        // Display a short human label, not a user's filesystem path, on the lock screen.
        let label = first.label.trimmingCharacters(in: .whitespacesAndNewlines)
        let display = label.isEmpty || label.contains("/") || label.rangeOfCharacter(from: .controlCharacters) != nil
            ? AppStrings.criticalRebuildableItem : String(label.prefix(65))
        return AppStrings.criticalSuggestion(display, size: StorageFormat.preciseBytes(first.bytes), count: plan.suggested.count)
    }

    func openCriticalSpaceAlert() {
        if presentedReview?.scope == .spaceGoal(CleanupNotificationPolicy.criticalSpaceBytes) { return }
        pendingCriticalReview = true
        resumeCriticalSpaceAlert()
    }

    func resumeCriticalSpaceAlert() {
        guard pendingCriticalReview, !isWorking, !isPresentingPrompt else { return }
        pendingCriticalReview = false
        destination = .overview
        criticalReviewNotice = nil
        guard canStartQuickCleanup else { criticalReviewNotice = AppStrings.criticalReviewBlocked; return }
        storage.refresh()
        guard needsCriticalReview else { return }
        if canReuseRecentAudit(), !freeSpacePlan(target: CleanupNotificationPolicy.criticalSpaceBytes).suggested.isEmpty {
            finishCriticalSpaceReview()
        } else {
            runScan(forQuickCleanup: false, preserveSelection: true, forCriticalReview: true)
        }
    }

    private var needsCriticalReview: Bool {
        guard let free = storage.validFreeBytes, totalBytes != nil, plannerVolumeDevice != nil else {
            criticalReviewNotice = AppStrings.criticalUnknownCapacity
            return false
        }
        guard free < CleanupNotificationPolicy.criticalSpaceBytes else {
            criticalReviewNotice = AppStrings.criticalRecovered
            return false
        }
        return true
    }

    func finishCriticalSpaceReview() {
        guard needsCriticalReview, let auditSession, isDiscoveryCurrent else { return }
        let target = CleanupNotificationPolicy.criticalSpaceBytes
        let suggested = freeSpacePlan(target: target).suggested
        guard let review = CleanupReview(auditURL: auditSession.auditURL, candidates: suggested, scope: .spaceGoal(target)) else {
            criticalReviewNotice = AppStrings.criticalNoItems
            return
        }
        presentedReview = review
    }
}
