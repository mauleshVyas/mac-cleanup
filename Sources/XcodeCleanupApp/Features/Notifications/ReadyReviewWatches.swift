//  Created by Maulesh Vyas on 26/11/2026.
import Foundation
import Observation
import XcodeCleanupCore

@MainActor @Observable
final class ReadyReviewWatches {
    struct Entry: Codable, Identifiable {
        let watch: ReadyReviewWatch
        let label: String
        var sent = false
        var id: UUID { watch.id }
    }
    private static let key = "cleanup.ready-review-watches.v1"
    private let defaults: UserDefaults
    private(set) var entries: [Entry]
    private(set) var offers: [String: Entry] = [:]
    private var reportID: UUID?
    private let limit = 20

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let decoded = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
        entries = decoded.count <= limit && Set(decoded.map(\.id)).count == decoded.count
            ? decoded.filter { !$0.watch.isExpired(at: .now) } : []
    }

    func prepare(report: CleanupRunReport, approved: [CleanupCandidate], result: ApplyResult,
                 payload: AuditPayload, policy: CleanupPreferences) {
        offers = [:]
        reportID = report.id
        let groups = Dictionary(grouping: approved, by: \.id)
        let skips = Dictionary(grouping: result.skippedItems, by: \.id)
        let disallowed = Set(result.results.map(\.id) + (result.notAttemptedIDs ?? []))
        for (id, rows) in skips {
            guard rows.count == 1, let row = rows.first, row.kind == "busy", !disallowed.contains(id),
                  let group = groups[id], group.count == 1, let candidate = group.first,
                  candidate.id.utf8.elementsEqual(row.id.utf8), let path = row.path,
                  candidate.path?.utf8.elementsEqual(path.utf8) == true,
                  let watch = ReadyReviewWatch(candidate: candidate, audit: payload, discoveryScope: policy.auditArguments)
            else { continue }
            offers[id] = Entry(watch: watch, label: candidate.label)
        }
    }

    func offer(for id: String, report: UUID) -> Entry? {
        guard report == reportID, let entry = offers[id], !entry.watch.isExpired(at: .now) else { return nil }
        return entry
    }

    func existing(_ offer: Entry) -> Entry? {
        entries.first { $0.watch.candidateID == offer.watch.candidateID && $0.watch.path == offer.watch.path }
    }

    func add(_ id: String, report: UUID) {
        prune()
        guard entries.count < limit, let entry = offer(for: id, report: report), existing(entry) == nil else { return }
        entries.append(entry)
        save()
    }
    var isFull: Bool { entries.count >= limit }
    func prune() {
        if entries.contains(where: { $0.watch.isExpired(at: .now) }) {
            entries.removeAll { $0.watch.isExpired(at: .now) }; save()
        }
    }
    func remove(_ id: UUID) { entries.removeAll { $0.id == id }; save() }
    func markSent(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].sent = true
        save()
    }
    private func save() {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: Self.key) }
    }
}

extension CleanupModel {
    func checkReadyWatches(in session: AuditSession) async {
        readyWatches.prune()
        func canSend() -> Bool {
            isDiscoveryCurrent && auditSession?.auditURL == session.auditURL && !Task.isCancelled &&
                preferences.notificationsEnabled && preferences.scheduledChecksEnabled &&
                !CleanupNotificationPolicy.isQuietHour(now: .now, preferences: preferences, calendar: .current)
        }
        guard canSend(), readyWatches.entries.contains(where: { !$0.sent }), await notificationDelivery.isAuthorized() else { return }
        for entry in readyWatches.entries where !entry.sent {
            guard canSend(), readyWatches.entries.contains(where: { $0.id == entry.id && !$0.sent }),
                  entry.watch.matchingCandidate(in: session.payload, discoveryScope: preferences.auditArguments) != nil else { continue }
            do {
                try await notificationDelivery.sendReadyReview(entry.id)
                readyWatches.markSent(entry.id)
            } catch { settingsMessage = AppStrings.notificationFailed(error.localizedDescription) }
        }
    }

    func openReadyReview(_ route: ReadyReviewRoute) {
        pendingReadyRoute = route
        resumeReadyReview()
    }

    func resumeReadyReview() {
        guard let route = pendingReadyRoute, !isWorking, !isPresentingPrompt else { return }
        pendingReadyRoute = nil
        readyWatches.prune()
        guard readyWatches.entries.contains(where: { $0.id == route.id && $0.sent }) else {
            statusMessage = AppStrings.readyUnavailable; return
        }
        runScan(forQuickCleanup: false, preserveSelection: true, readyID: route.id)
    }

    func finishReadyReview(_ id: UUID, session: AuditSession) {
        guard !isPresentingPrompt, let entry = readyWatches.entries.first(where: { $0.id == id && $0.sent }),
              let candidate = entry.watch.matchingCandidate(in: session.payload, discoveryScope: preferences.auditArguments),
              let review = CleanupReview(auditURL: session.auditURL, candidates: [candidate], scope: .row) else {
            statusMessage = AppStrings.readyUnavailable; return
        }
        presentedReview = review
    }
}
