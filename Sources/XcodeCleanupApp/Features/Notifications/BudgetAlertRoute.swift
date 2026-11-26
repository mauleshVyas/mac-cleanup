//
//  BudgetAlertRoute.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.
//
import UserNotifications

/// A notification can request navigation, not supply paths, candidate IDs or approval.
struct BudgetAlertRoute: Equatable, Sendable {
    static let category = "mac-cleanup.workspace-budget.v1"
    static let reviewAction = "mac-cleanup.review-test-bundles"
    static let workspaceKey = "workspaceID"
    let workspaceID: String

    init?(_ id: String?) {
        guard let id else { return nil }
        let parts = id.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, ["mobilebuildmcp", "xcodebuildmcp"].contains(parts[0]),
              !parts[1].isEmpty, ![".", ".."].contains(parts[1]), !id.contains("/"),
              id.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        workspaceID = id
    }

    init?(content: UNNotificationContent, action: String) {
        guard content.categoryIdentifier == Self.category,
              [Self.reviewAction, UNNotificationDefaultActionIdentifier].contains(action) else { return nil }
        self.init(content.userInfo[Self.workspaceKey] as? String)
    }

    func attach(to content: UNMutableNotificationContent) {
        content.categoryIdentifier = Self.category
        content.userInfo = [Self.workspaceKey: workspaceID]
    }

    static var notificationCategory: UNNotificationCategory {
        let action = UNNotificationAction(identifier: reviewAction, title: AppStrings.reviewTestBundles, options: .foreground)
        return UNNotificationCategory(identifier: category, actions: [action], intentIdentifiers: [], options: [])
    }
}

/// OS callbacks are events, not scene state. Keep the latest cold-launch intent
/// until the app can open its window, then deliver subsequent clicks directly.
@MainActor
final class AlertHandoff<Route> {
    private var pending: Route?
    private var open: ((Route) -> Void)?

    func receive(_ route: Route) {
        if let open { open(route) } else { pending = route }
    }

    func connect(_ handler: @escaping (Route) -> Void) {
        open = handler
        if let route = pending {
            pending = nil
            handler(route)
        }
    }
}

typealias BudgetAlertHandoff = AlertHandoff<BudgetAlertRoute>
