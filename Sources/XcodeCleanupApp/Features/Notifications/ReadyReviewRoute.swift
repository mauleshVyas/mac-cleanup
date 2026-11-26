//  Created by Maulesh Vyas on 26/11/2026.
import UserNotifications

/// Only an opaque local watch ID crosses Notification Center. It conveys no file authority.
struct ReadyReviewRoute: Equatable, Sendable {
    static let category = "mac-cleanup.ready-watch.v1"
    static let action = "mac-cleanup.review-watched-item"
    let id: UUID

    init(id: UUID) { self.id = id }

    init?(content: UNNotificationContent, action: String) {
        guard content.categoryIdentifier == Self.category,
              [Self.action, UNNotificationDefaultActionIdentifier].contains(action),
              let raw = content.userInfo["watch"] as? String, let id = UUID(uuidString: raw) else { return nil }
        self.id = id
    }

    func attach(to content: UNMutableNotificationContent) {
        content.categoryIdentifier = Self.category
        content.userInfo = ["watch": id.uuidString]
    }

    static var notificationCategory: UNNotificationCategory {
        .init(identifier: category, actions: [.init(identifier: action, title: AppStrings.reviewWatchedItem, options: .foreground)],
              intentIdentifiers: [], options: [])
    }
}
