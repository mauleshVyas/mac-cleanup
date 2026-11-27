//
//  CleanupDependencies.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//
import Foundation
import UserNotifications
import XcodeCleanupCore

/// Production uses the same safety engine; tests substitute non-mutating fakes.
protocol CleanupOperations: Sendable {
    func audit(scanRoots: [URL], preferences: CleanupPreferences, requireIdle: Bool,
               progress: @escaping @Sendable (ScanStage) -> Void) async throws -> AuditSession
    func recheck(_ issue: ScanIssue, preferences: CleanupPreferences,
                 progress: @escaping @Sendable (ScanStage) -> Void) async throws -> ScanRecheck
    func apply(auditSession: AuditSession, selectedIDs: [String],
               allowIrreversibleSimulatorDeletion: Bool) async throws -> ApplyOutcome
    func restore(_ item: StagedTrashItem) async throws -> TrashRestoreResult
    func preflightRestore(_ items: [StagedTrashItem]) async throws
    func restoreBatch(_ items: [StagedTrashItem]) async throws -> BatchRestoreResult
    func permanentlyDelete(_ items: [StagedTrashItem]) async throws -> PermanentDeleteResult
}
extension CleanupService: CleanupOperations {}

extension CleanupOperations {
    // Non-production fixtures that do not implement batch restore fail closed.
    func preflightRestore(_ items: [StagedTrashItem]) async throws { throw CocoaError(.featureUnsupported) }
    func restoreBatch(_ items: [StagedTrashItem]) async throws -> BatchRestoreResult { throw CocoaError(.featureUnsupported) }
}

enum StorageAlertRoute: Sendable {
    case budget(BudgetAlertRoute), criticalSpace

    func attach(to content: UNMutableNotificationContent) {
        switch self {
        case .budget(let route): route.attach(to: content)
        case .criticalSpace: content.categoryIdentifier = CriticalSpaceRoute.category
        }
    }
}

protocol StorageNotificationDelivery: Sendable {
    func isAuthorized() async -> Bool
    func send(id: String, title: String, body: String, route: StorageAlertRoute?) async throws
    func sendReadyReview(_ id: UUID) async throws
}

extension StorageNotificationDelivery {
    func sendReadyReview(_ id: UUID) async throws { throw CocoaError(.featureUnsupported) }
}

struct SystemStorageNotificationDelivery: StorageNotificationDelivery {
    func sendReadyReview(_ id: UUID) async throws {
        let content = UNMutableNotificationContent()
        content.title = AppStrings.readyAlertTitle
        content.body = AppStrings.readyAlertBody
        ReadyReviewRoute(id: id).attach(to: content)
        try await UNUserNotificationCenter.current().add(.init(identifier: "mac-cleanup.ready." + id.uuidString, content: content, trigger: nil))
    }
    func isAuthorized() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized
    }
    func send(id: String, title: String, body: String, route: StorageAlertRoute?) async throws {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        route?.attach(to: content)
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}
