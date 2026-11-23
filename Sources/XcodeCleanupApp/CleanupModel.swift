import AppKit
import Foundation
import Observation
import ServiceManagement
import UserNotifications
import XcodeCleanupCore

enum CleanupDestination: String, CaseIterable, Identifiable {
    case overview
    case growth
    case guidance
    case smartCleanup
    case developer
    case caches
    case logs
    case largeFiles
    case applications
    case systemData
    case protected
    case staged

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: AppStrings.overview
        case .growth: AppStrings.whatGrew
        case .guidance: AppStrings.scanGuidance
        case .smartCleanup: AppStrings.smartCleanup
        case .developer: AppStrings.developer
        case .caches: AppStrings.caches
        case .logs: AppStrings.logs
        case .largeFiles: AppStrings.largeFiles
        case .applications: AppStrings.applications
        case .systemData: AppStrings.systemData
        case .protected: AppStrings.protected
        case .staged: AppStrings.staged
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "gauge.with.dots.needle.50percent"
        case .growth: "chart.bar.xaxis"
        case .guidance: "questionmark.circle"
        case .smartCleanup: "sparkles"
        case .developer: "hammer"
        case .caches: "shippingbox"
        case .logs: "doc.text.magnifyingglass"
        case .largeFiles: "doc.badge.ellipsis"
        case .applications: "square.grid.2x2"
        case .systemData: "internaldrive"
        case .protected: "lock.shield"
        case .staged: "trash"
        }
    }

    var area: CleanupArea? {
        switch self {
        case .developer: .developer
        case .caches: .caches
        case .logs: .logs
        case .largeFiles: .largeFiles
        case .applications: .applications
        case .systemData: .systemData
        default: nil
        }
    }
}

@MainActor
@Observable
final class CleanupModel {
    var auditSession: AuditSession?
    var selectedIDs: Set<String> = []
    var stagedItems: [StagedTrashItem]
    var destination: CleanupDestination = .overview
    var filter: CleanupFilter = .all
    var sort: CandidateSort = .size
    var searchText = ""
    var isWorking = false
    var statusMessage = AppStrings.statusReady
    var errorMessage: String?
    var isShowingError = false
    var presentedReview: CleanupReview?
    var presentedCleanupReport: CleanupRunReport?
    var lastCleanupReport: CleanupRunReport?
    var lastOutcomeMessage: String?
    let storage: MenuBarStorage
    var preferences: CleanupPreferences {
        didSet { preferencesDidChange(from: oldValue) }
    }
    var scanCompletedAt: Date?
    var settingsMessage: String?
    var backgroundCheckMessage: String?
    var isUpdatingSystemSettings = false
    var loginEnabled = false
    var loginNeedsApproval = false
    var notificationsAuthorized = false
    var selectedStagedIDs: Set<String> = []
    var presentedStagedReview: StagedTrashReview?
    var restoringItem: StagedTrashItem?
    var schedule: ScanSchedule {
        didSet {
            if let data = try? JSONEncoder().encode(schedule) {
                defaults.set(data, forKey: Self.scheduleKey)
            }
        }
    }
    var scheduleNow = Date()
    var history = StorageHistory()
    var historyMessage: String?
    var growthBaselineID: String?
    var editingProject: ProjectPolicyDraft?
    var scanLifecycle = ScanLifecycle()
    var scanStage: ScanStage = .preparing
    var scanStartedAt: Date?
    var scanIssues: [ScanIssue] = []
    var recheckMessage: String?
    var notificationPreview: String?
    var settingsTab = 0
    var projectSearchText = ""
    var notificationState: CleanupNotificationState {
        didSet {
            if let data = try? JSONEncoder().encode(notificationState) {
                defaults.set(data, forKey: Self.notificationStateKey)
            }
        }
    }
    private var notificationScan: CleanupNotificationScan?
    private var notificationDeliveryInProgress = false
    private var historyCanSave = true
    private let stagedItemsCanSave: Bool

    private let service: any CleanupOperations
    private let notificationDelivery: any StorageNotificationDelivery
    private let defaults: UserDefaults
    private var lastScanCompletedAt: ContinuousClock.Instant?
    private var scannedPreferences: CleanupPreferences?
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private(set) var scanTask: Task<Void, Never>?
    @ObservationIgnored private(set) var cleanupTask: Task<Void, Never>?
    private static let preferencesKey = "cleanup.preferences.v1"
    private static let notificationDateKey = "cleanup.lastNotificationAt.v1"
    private static let scheduleKey = "cleanup.schedule.v1"
    private static let notificationStateKey = "cleanup.notifications.v2"

    init(defaults: UserDefaults = .standard, service: any CleanupOperations = CleanupService(),
         notificationDelivery: any StorageNotificationDelivery = SystemStorageNotificationDelivery(),
         loadPersistedData: Bool = true, startMonitoring: Bool = true, storage: MenuBarStorage? = nil) {
        self.defaults = defaults
        self.stagedItemsCanSave = loadPersistedData
        self.service = service
        self.notificationDelivery = notificationDelivery
        self.storage = storage ?? MenuBarStorage()
        stagedItems = loadPersistedData ? StagedTrashStore.load() : []
        let loadedPreferences: CleanupPreferences
        if let data = defaults.data(forKey: Self.preferencesKey),
           let saved = try? JSONDecoder().decode(CleanupPreferences.self, from: data) {
            loadedPreferences = saved.normalized
        } else {
            loadedPreferences = CleanupPreferences()
        }
        preferences = loadedPreferences
        if let data = defaults.data(forKey: Self.notificationStateKey),
           let value = try? JSONDecoder().decode(CleanupNotificationState.self, from: data) {
            notificationState = value
        } else {
            // The legacy shared timestamp has no type. It may throttle routine
            // suggestions, but must never suppress the first low-space warning.
            notificationState = CleanupNotificationState(lastCleanupSentAt:
                defaults.object(forKey: Self.notificationDateKey) as? Date)
        }
        schedule = ScanSchedule.loadOrCreate(in: defaults, key: Self.scheduleKey, now: .now,
                                             intervalHours: loadedPreferences.checkIntervalHours)
        do { history = loadPersistedData ? try StorageHistory.load() : StorageHistory() }
        catch {
            historyMessage = AppStrings.historyLoadFailed(error.localizedDescription)
            historyCanSave = false
        }
        if !loadPersistedData { historyCanSave = false }
        if startMonitoring { monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30), tolerance: .seconds(5)) }
                catch { return }
                await self?.monitorTick()
            }
        } }
    }

    deinit { monitorTask?.cancel(); scanTask?.cancel() }

    var candidates: [CleanupCandidate] {
        (auditSession?.payload.candidates ?? []).filter { !preferences.excludes(path: $0.path) }
    }

    var isPresentingPrompt: Bool {
        presentedReview != nil || presentedStagedReview != nil || restoringItem != nil
            || presentedCleanupReport != nil || isShowingError || editingProject != nil
    }

    var canStartQuickCleanup: Bool {
        !isWorking && !isPresentingPrompt && preferences.invalidProjectPolicyIDs.isEmpty
    }

    var destinationCandidates: [CleanupCandidate] {
        switch destination {
        case .overview:
            return candidates
        case .smartCleanup:
            return candidates.filter(\.isRecommended)
        case .protected:
            return candidates.filter { $0.risk == .preserve }
        case .staged:
            return []
        default:
            guard let area = destination.area else { return [] }
            return candidates.filter { $0.area == area }
        }
    }

    var filteredCandidates: [CleanupCandidate] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = destinationCandidates.filter { candidate in
            let matchesFilter: Bool = switch filter {
            case .actionable: candidate.isActionable
            case .recommended: candidate.isRecommended
            case .all: true
            case .preserve: candidate.risk == .preserve
            }
            let matchesSearch = query.isEmpty
                || candidate.label.localizedCaseInsensitiveContains(query)
                || candidate.category.localizedCaseInsensitiveContains(query)
                || candidate.reason.localizedCaseInsensitiveContains(query)
                || candidate.path?.localizedCaseInsensitiveContains(query) == true
            return matchesFilter && matchesSearch
        }

        switch sort {
        case .size:
            return filtered.sorted { lhs, rhs in
                lhs.bytes == rhs.bytes
                    ? lhs.label.localizedStandardCompare(rhs.label) == .orderedAscending
                    : lhs.bytes > rhs.bytes
            }
        case .name:
            return filtered.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        case .risk:
            let order: [CandidateRisk: Int] = [.regenerable: 0, .destructive: 1, .preserve: 2]
            return filtered.sorted { lhs, rhs in
                order[lhs.risk, default: 3] == order[rhs.risk, default: 3]
                    ? lhs.bytes > rhs.bytes
                    : order[lhs.risk, default: 3] < order[rhs.risk, default: 3]
            }
        }
    }

    var selectedCandidates: [CleanupCandidate] {
        candidates.filter { selectedIDs.contains($0.id) && $0.isActionable }
    }

    var selectedBytes: UInt64 {
        selectedCandidates.reduce(0) { $0 + $1.bytes }
    }

    var selectableFilteredIDs: Set<String> {
        CleanupSelection.actionableIDs(in: filteredCandidates)
    }

    var recommendedFilteredIDs: Set<String> {
        Set(filteredCandidates.lazy.filter(\.isRecommended).map(\.id))
    }

    var hasUnselectedFilteredCandidates: Bool {
        !selectableFilteredIDs.subtracting(selectedIDs).isEmpty
    }

    var actionableBytes: UInt64 {
        auditSession?.payload.actionableBytes ?? 0
    }

    var recommendedBytes: UInt64 {
        CleanupNotificationPolicy.totalBytes(candidates.lazy.filter(\.isRecommended).map(\.bytes))
    }

    var reviewBytes: UInt64 {
        candidates.lazy.filter { $0.risk == .destructive }.reduce(0) { $0 + $1.bytes }
    }

    var protectedBytes: UInt64 {
        candidates.lazy.filter { $0.risk == .preserve }.reduce(0) { $0 + $1.bytes }
    }

    var freeBytes: UInt64? { storage.freeBytes }
    var totalBytes: UInt64? { storage.totalBytes }
    var scanTimestampText: String {
        guard let scanCompletedAt else { return AppStrings.menuNoScan }
        return AppStrings.scanTimestamp(scanCompletedAt.formatted(date: .abbreviated, time: .shortened))
    }
    var isDiscoveryCurrent: Bool {
        scanLifecycle.hasCurrentResults && preferences.invalidProjectPolicyIDs.isEmpty
            && scannedPreferences?.hasSameDiscoveryPolicy(as: preferences) == true
    }

    var topOpportunities: [CleanupCandidate] {
        Array(candidates.filter(\.isActionable).sorted { $0.bytes > $1.bytes }.prefix(5))
    }

    func candidates(for destination: CleanupDestination) -> [CleanupCandidate] {
        switch destination {
        case .overview: return candidates
        case .growth, .guidance: return []
        case .smartCleanup: return candidates.filter(\.isRecommended)
        case .protected: return candidates.filter { $0.risk == .preserve }
        case .staged: return []
        default:
            guard let area = destination.area else { return [] }
            return candidates.filter { $0.area == area }
        }
    }

    func bytes(for destination: CleanupDestination) -> UInt64 {
        if destination == .staged { return stagedItems.reduce(0) { $0 + $1.logicalBytes } }
        return candidates(for: destination).reduce(0) { $0 + $1.bytes }
    }

    func scan() {
        runScan(forQuickCleanup: false)
    }

    func requestQuickCleanup() {
        guard canStartQuickCleanup else { return }
        destination = .smartCleanup
        searchText = ""
        filter = .all

        // Audit classifications get stale. Only reuse a very recent scan; the
        // apply engine will still revalidate every path before moving it.
        if isDiscoveryCurrent, let lastScanCompletedAt,
           lastScanCompletedAt.duration(to: .now) < .seconds(120) {
            presentQuickReview()
        } else {
            runScan(forQuickCleanup: true)
        }
    }

    private func runScan(forQuickCleanup: Bool, scheduled: Bool = false) {
        guard !isWorking, !isPresentingPrompt else { return }
        guard preferences.invalidProjectPolicyIDs.isEmpty else {
            statusMessage = AppStrings.invalidProjectRules
            return
        }
        let retainedSelection = forQuickCleanup ? Set(selectedCandidates) : []
        guard let runID = scanLifecycle.begin() else { return }
        isWorking = true
        scanStage = .preparing
        scanStartedAt = .now
        recheckMessage = nil
        notificationScan = nil
        errorMessage = nil
        lastScanCompletedAt = nil
        statusMessage = AppStrings.scanning
        schedule.started(at: .now)
        let policy = preferences
        scanTask = Task { [self] in
            defer {
                if scanLifecycle.id == runID { scanLifecycle.finish(runID, succeeded: false) }
                isWorking = false
                scanTask = nil
            }
            do {
                let session = try await service.audit(scanRoots: [], preferences: policy, requireIdle: scheduled) { [weak self] stage in
                    Task { @MainActor in
                        guard let self, self.scanLifecycle.accepts(runID) else { return }
                        self.scanStage = stage
                        self.statusMessage = AppStrings.scanStage(stage)
                    }
                }
                try Task.checkCancellation()
                guard scanLifecycle.accepts(runID) else { throw CancellationError() }
                guard policy.hasSameDiscoveryPolicy(as: preferences) else {
                    statusMessage = AppStrings.policyChanged
                    schedule.deferred(at: .now, reason: AppStrings.policyChanged)
                    return
                }
                auditSession = session
                scanIssues = session.payload.scanIssues ?? []
                scanLifecycle.finish(runID, succeeded: true)
                scannedPreferences = policy
                lastScanCompletedAt = .now
                scanCompletedAt = .now
                storage.refresh()
                schedule.succeeded(at: .now, intervalHours: preferences.checkIntervalHours)
                recordHistory(session)
                notificationState.observeWorkspaces(session.payload.testProductWorkspaces ?? [],
                    scanID: session.directoryURL.lastPathComponent,
                    scope: session.payload.host + "|" + session.payload.home + "|" + policy.auditArguments.joined(separator: "\n"),
                    observedAt: .now, isComplete: true)
                notificationScan = CleanupNotificationScan(id: session.directoryURL.lastPathComponent,
                    completedAt: .now, eligibleBytes: recommendedBytes, isAccepted: true, isComplete: true,
                    isScheduled: scheduled, isDiscoveryCurrent: true)
                selectedIDs = Set(candidates.lazy.filter { retainedSelection.contains($0) }.map(\.id))
                statusMessage = AppStrings.scanComplete(candidates.count)
                if forQuickCleanup { presentQuickReview() }
                if scheduled {
                    backgroundCheckMessage = AppStrings.backgroundCheckComplete(scanTimestampText)
                }
                await sendStorageNotifications()
            } catch is CancellationError {
                notificationState.invalidateWorkspaceObservations()
                schedule.deferred(at: .now, reason: AppStrings.scanCancelled)
                statusMessage = AppStrings.scanCancelled
            } catch {
                notificationState.invalidateWorkspaceObservations()
                schedule.deferred(at: .now, reason: error.localizedDescription)
                if scheduled {
                    backgroundCheckMessage = AppStrings.backgroundCheckDeferred(error.localizedDescription)
                    statusMessage = AppStrings.backgroundCheckSkipped
                } else {
                    errorMessage = error.localizedDescription
                    isShowingError = true
                    statusMessage = AppStrings.scanFailed
                }
            }
        }
    }

    var isScanning: Bool { scanLifecycle.id != nil }

    func cancelScan() {
        guard isScanning, !scanLifecycle.isCancelling else { return }
        scanLifecycle.cancel()
        scanTask?.cancel()
        statusMessage = AppStrings.scanCancelling
    }

    func recheck(_ issue: ScanIssue) {
        guard !isWorking, !isPresentingPrompt, issue.canRecheck,
              preferences.invalidProjectPolicyIDs.isEmpty, let runID = scanLifecycle.begin() else { return }
        isWorking = true
        scanStage = .preparing
        scanStartedAt = .now
        lastScanCompletedAt = nil
        notificationScan = nil
        notificationState.invalidateWorkspaceObservations()
        recheckMessage = nil
        statusMessage = AppStrings.scanStage(.preparing)
        let policy = preferences
        scanTask = Task { [self] in
            defer {
                scanLifecycle.finish(runID, succeeded: false)
                isWorking = false
                scanTask = nil
            }
            do {
                let result = try await service.recheck(issue, preferences: policy) { [weak self] stage in
                    Task { @MainActor in
                        guard let self, self.scanLifecycle.accepts(runID) else { return }
                        self.scanStage = stage
                        self.statusMessage = AppStrings.scanStage(stage)
                    }
                }
                try Task.checkCancellation()
                guard scanLifecycle.accepts(runID), policy.hasSameDiscoveryPolicy(as: preferences) else { throw CancellationError() }
                let exactPathCheck = ["access", "paths"].contains(issue.group)
                scanIssues.removeAll {
                    exactPathCheck ? ($0.group == issue.group && $0.path == issue.path) : $0.group == issue.group
                }
                let existing = Set(scanIssues.map(\.id))
                scanIssues += result.issues.filter { !existing.contains($0.id) }
                recheckMessage = result.issues.contains {
                    exactPathCheck ? ($0.group == issue.group && $0.path == issue.path) : $0.id == issue.id
                }
                    ? AppStrings.recheckStillBlocked : AppStrings.recheckNoLongerReported
                statusMessage = AppStrings.recheckComplete
            } catch is CancellationError {
                statusMessage = AppStrings.scanCancelled
            } catch {
                recheckMessage = AppStrings.recheckFailed(error.localizedDescription)
                statusMessage = AppStrings.scanFailed
            }
        }
    }

    private func presentQuickReview() {
        guard let auditSession else { return }
        presentedReview = CleanupReview.recommended(auditURL: auditSession.auditURL, candidates: candidates)
    }

    func selectRecommended() {
        guard !isWorking, isDiscoveryCurrent else { return }
        selectedIDs = Set(candidates.lazy.filter(\.isRecommended).map(\.id))
        destination = .smartCleanup
        filter = .all
        searchText = ""
    }

    func selectRecommendedVisible() {
        guard !isWorking, isDiscoveryCurrent else { return }
        selectedIDs.formUnion(recommendedFilteredIDs)
    }

    func selectAllVisible() {
        guard !isWorking, isDiscoveryCurrent else { return }
        selectedIDs.formUnion(selectableFilteredIDs)
    }

    func clearSelection() {
        guard !isWorking else { return }
        selectedIDs.removeAll()
    }

    func toggleSelection(_ candidate: CleanupCandidate) {
        guard !isWorking, isDiscoveryCurrent, candidate.isActionable else { return }
        if selectedIDs.contains(candidate.id) {
            selectedIDs.remove(candidate.id)
        } else {
            selectedIDs.insert(candidate.id)
        }
    }

    func presentSelectedReview() {
        guard !isWorking, !isPresentingPrompt, let auditSession else { return }
        guard isDiscoveryCurrent else { showProblem(AppStrings.freshScanRequired); return }
        presentedReview = CleanupReview(auditURL: auditSession.auditURL, candidates: selectedCandidates)
    }

    private func reviewCandidates(_ review: CleanupReview) -> [CleanupCandidate] {
        review.isRecommendedOnly ? candidates.filter(\.isRecommended) : selectedCandidates
    }

    func isCurrent(_ review: CleanupReview) -> Bool {
        !isWorking && isDiscoveryCurrent && review.matches(auditURL: auditSession?.auditURL, candidates: reviewCandidates(review))
    }

    func applyReviewedSelection(_ review: CleanupReview, allowIrreversible: Bool) -> Bool {
        guard !isWorking, isDiscoveryCurrent, presentedReview?.id == review.id, let auditSession,
              let ids = review.approvedIDs(
                auditURL: auditSession.auditURL,
                candidates: reviewCandidates(review),
                allowIrreversible: allowIrreversible
              ) else { return false }
        invalidateDiscovery()
        presentedReview = nil
        isWorking = true
        errorMessage = nil
        lastOutcomeMessage = nil
        lastCleanupReport = nil
        statusMessage = AppStrings.applyingSelection
        cleanupTask = Task { [self] in
            defer { cleanupTask = nil }
            do {
                let outcome = try await service.apply(
                    auditSession: auditSession,
                    selectedIDs: ids,
                    allowIrreversibleSimulatorDeletion: allowIrreversible
                )
                stagedItems = StagedTrashStore.merging(stagedItems, with: outcome.stagedItems)
                let warnings = [outcome.trackingWarning, saveStagedItems()].compactMap { $0 }
                selectedIDs = []
                let report = CleanupRunReport(result: outcome.result, approved: review.candidates, warnings: warnings)
                lastCleanupReport = report
                presentedCleanupReport = report
                lastOutcomeMessage = report.summary
                statusMessage = report.title
                isWorking = false
                storage.refresh()
            } catch {
                finishCleanup(summary: nil, problems: [error.localizedDescription])
            }
        }
        return true
    }

    var selectedStagedItems: [StagedTrashItem] {
        stagedItems.filter { selectedStagedIDs.contains($0.id) }
    }

    func presentStagedDeletion() {
        guard !isWorking, !isPresentingPrompt else { return }
        presentedStagedReview = StagedTrashReview(items: selectedStagedItems)
    }

    func deleteStagedPermanently(_ review: StagedTrashReview) -> Bool {
        guard !isWorking, presentedStagedReview?.id == review.id,
              let reviewedItems = review.approvedItems(currentItems: stagedItems) else { return false }
        invalidateDiscovery()
        presentedStagedReview = nil
        isWorking = true
        errorMessage = nil
        lastOutcomeMessage = nil
        lastCleanupReport = nil
        statusMessage = AppStrings.deletingStaged
        Task {
            do {
                let result = try await service.permanentlyDelete(reviewedItems)
                let gone = Set(result.deletedPaths + result.missingPaths)
                stagedItems.removeAll { gone.contains($0.path) }
                selectedStagedIDs.subtract(gone)
                let problems = [result.failure, saveStagedItems()].compactMap { $0 }
                let summary = AppStrings.permanentOutcome(
                    deleted: result.deletedPaths.count,
                    missing: result.missingPaths.count,
                    recovered: AppStrings.freeSpaceChange(before: result.freeBytesBefore, after: result.freeBytesAfter)
                )
                finishCleanup(summary: summary, problems: problems)
            } catch {
                finishCleanup(summary: nil, problems: [error.localizedDescription])
            }
        }
        return true
    }

    func presentRestore(_ item: StagedTrashItem) {
        guard !isWorking, !isPresentingPrompt, item.originalPath != nil, stagedItems.contains(item) else { return }
        restoringItem = item
    }

    func restoreReviewedItem(_ item: StagedTrashItem) -> Bool {
        guard !isWorking, restoringItem == item, stagedItems.filter({ $0.id == item.id }) == [item] else { return false }
        invalidateDiscovery()
        restoringItem = nil
        isWorking = true
        errorMessage = nil
        lastOutcomeMessage = nil
        lastCleanupReport = nil
        statusMessage = AppStrings.restoring
        Task {
            do {
                let result = try await service.restore(item)
                stagedItems.removeAll { $0 == item }
                selectedStagedIDs.remove(item.id)
                let problems = [saveStagedItems()].compactMap { $0 }
                finishCleanup(summary: AppStrings.restored(result.restoredPath), problems: problems)
            } catch { finishCleanup(summary: nil, problems: [error.localizedDescription]) }
        }
        return true
    }

    private func saveStagedItems() -> String? {
        guard stagedItemsCanSave else { return nil }
        do {
            try StagedTrashStore.save(stagedItems)
            return nil
        } catch {
            return AppStrings.stagedSaveFailed(error.localizedDescription)
        }
    }

    private func finishCleanup(summary: String?, problems: [String]) {
        lastOutcomeMessage = summary
        lastScanCompletedAt = nil
        isWorking = false
        storage.refresh()
        if problems.isEmpty {
            scan()
        } else {
            statusMessage = AppStrings.cleanupError
            showProblem(([summary].compactMap { $0 } + problems).joined(separator: "\n\n"))
        }
    }

    private func showProblem(_ message: String) {
        errorMessage = message
        isShowingError = true
    }

    func showLastCleanupReport() {
        guard !isWorking, !isPresentingPrompt else { return }
        presentedCleanupReport = lastCleanupReport
    }

    func rescanAfterCleanupReport() {
        guard !isWorking, presentedCleanupReport != nil else { return }
        presentedCleanupReport = nil
        scan()
    }

    private func preferencesDidChange(from old: CleanupPreferences) {
        if let data = try? JSONEncoder().encode(preferences.normalized) {
            defaults.set(data, forKey: Self.preferencesKey)
        }
        if !old.hasSameDiscoveryPolicy(as: preferences) {
            invalidateDiscovery()
            presentedReview = nil
            selectedIDs = []
            statusMessage = AppStrings.policyChanged
        }
        if old.checkIntervalHours != preferences.checkIntervalHours || old.scheduledChecksEnabled != preferences.scheduledChecksEnabled {
            schedule.reconfigure(at: .now, intervalHours: preferences.normalized.checkIntervalHours)
        }
    }

    private func invalidateDiscovery() {
        scanLifecycle.invalidate()
        notificationScan = nil
        notificationState.invalidateWorkspaceObservations()
        scannedPreferences = nil
        lastScanCompletedAt = nil
    }

    private func monitorTick() async {
        scheduleNow = .now
        storage.refresh()
        await sendStorageNotifications()
        if schedulingStatus == .ready {
            runScan(forQuickCleanup: false, scheduled: true)
        }
    }

    var schedulingStatus: ScanSchedule.Status {
        schedule.status(now: scheduleNow, enabled: preferences.scheduledChecksEnabled,
                        appIsActive: NSApp.isActive, hasSelection: !selectedIDs.isEmpty || !selectedStagedIDs.isEmpty,
                        isPresentingPrompt: isPresentingPrompt || editingProject != nil, isWorking: isWorking)
    }

    var scheduleStatusText: String {
        if !preferences.invalidProjectPolicyIDs.isEmpty { return AppStrings.invalidProjectRules }
        return AppStrings.scheduleStatus(schedulingStatus, retrying: schedule.failureReason != nil)
    }

    var isSchedulePaused: Bool { (schedule.pausedUntil ?? .distantPast) > scheduleNow }

    func toggleSchedulePause() {
        scheduleNow = .now
        if isSchedulePaused { schedule.resume() } else { schedule.pause(at: scheduleNow) }
    }

    var latestSnapshot: StorageSnapshot? {
        guard let payload = auditSession?.payload else { return history.snapshots.last }
        return history.snapshots.last { $0.scope == payload.host + "|" + payload.home }
    }

    var comparisonBaselines: [StorageSnapshot] {
        guard let latestSnapshot else { return [] }
        return history.snapshots.reversed().filter { $0.scope == latestSnapshot.scope && $0.id != latestSnapshot.id && $0.date <= latestSnapshot.date }
    }

    var growthComparison: StorageComparison? {
        guard let latestSnapshot else { return nil }
        let baseline = comparisonBaselines.first { $0.id == growthBaselineID } ?? comparisonBaselines.first
        return StorageComparison(current: latestSnapshot, baseline: baseline)
    }

    var comparisonBaseline: StorageSnapshot? {
        comparisonBaselines.first { $0.id == growthBaselineID } ?? comparisonBaselines.first
    }

    var projectWorkspaces: [TestProductWorkspace] {
        (auditSession?.payload.testProductWorkspaces ?? []).sorted {
            if ($0.bytes ?? 0) != ($1.bytes ?? 0) { return ($0.bytes ?? 0) > ($1.bytes ?? 0) }
            return ($0.name, $0.id) < ($1.name, $1.id)
        }
    }

    var missingProjectPolicies: [String] {
        preferences.projectPolicies.keys.filter { key in !projectWorkspaces.contains { $0.id == key } }.sorted()
    }

    func editProject(_ workspace: TestProductWorkspace) {
        guard !isWorking, !isPresentingPrompt else { return }
        editingProject = ProjectPolicyDraft(id: workspace.id, name: workspace.name, policy: preferences.policy(for: workspace.id))
    }

    func saveProjectPolicy(id: String, policy: ProjectRetentionPolicy?) {
        guard !isWorking else { return }
        preferences.projectPolicies[id] = policy?.normalized
        preferences.invalidProjectPolicyIDs.removeAll { $0 == id }
    }

    private func recordHistory(_ session: AuditSession) {
        guard let measurements = session.payload.storageMeasurements else { return }
        history.record(StorageSnapshot(id: session.directoryURL.lastPathComponent, date: .now,
                                       scope: session.payload.host + "|" + session.payload.home, measurements: measurements))
        if !comparisonBaselines.contains(where: { $0.id == growthBaselineID }) {
            growthBaselineID = comparisonBaselines.first?.id
        }
        guard historyCanSave else { return }
        do { try history.save(); historyMessage = nil }
        catch { historyMessage = AppStrings.historySaveFailed(error.localizedDescription) }
    }

    private func notificationDecisions() -> [CleanupNotificationDecision] {
        CleanupNotificationPolicy.decisions(preferences: preferences, state: notificationState,
            freeBytes: storage.freeBytes, scan: isDiscoveryCurrent ? notificationScan : nil,
            now: .now, calendar: .current)
    }

    func previewNotifications() {
        let decisions = notificationDecisions()
        notificationPreview = decisions.isEmpty ? AppStrings.noNotificationDue
            : AppStrings.previewOnly + "\n\n" + decisions.prefix(5).map {
                AppStrings.notificationTitle($0.kind) + "\n" + AppStrings.notificationBody($0)
            }.joined(separator: "\n\n")
    }

    func sendStorageNotifications() async {
        guard !notificationDeliveryInProgress, !notificationDecisions().isEmpty else { return }
        notificationDeliveryInProgress = true
        defer { notificationDeliveryInProgress = false }
        let authorized = await notificationDelivery.isAuthorized()
        guard preferences.notificationsEnabled, authorized else { return }
        for decision in notificationDecisions().prefix(3) {
            guard notificationDecisions().contains(decision) else { continue }
            do {
                try await notificationDelivery.send(id: "mac-cleanup." + decision.id,
                    title: AppStrings.notificationTitle(decision.kind), body: AppStrings.notificationBody(decision))
                notificationState.recordSuccessfulDelivery(decision, at: .now)
            } catch { settingsMessage = AppStrings.notificationFailed(error.localizedDescription) }
        }
    }

    func refreshSystemSettings() async {
        loginEnabled = SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval
        loginNeedsApproval = SMAppService.mainApp.status == .requiresApproval
        notificationsAuthorized = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized
    }

    func setLoginEnabled(_ enabled: Bool) {
        guard !isUpdatingSystemSettings else { return }
        isUpdatingSystemSettings = true
        settingsMessage = nil
        Task {
            defer { isUpdatingSystemSettings = false }
            do {
                if enabled { try SMAppService.mainApp.register() }
                else { try await SMAppService.mainApp.unregister() }
            } catch { settingsMessage = AppStrings.loginFailed(error.localizedDescription) }
            await refreshSystemSettings()
        }
    }

    func setNotificationsEnabled(_ enabled: Bool) {
        guard !isUpdatingSystemSettings else { return }
        settingsMessage = nil
        if !enabled {
            preferences.notificationsEnabled = false
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
            return
        }
        isUpdatingSystemSettings = true
        Task {
            defer { isUpdatingSystemSettings = false }
            do {
                let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                preferences.notificationsEnabled = granted
                if !granted { settingsMessage = AppStrings.notificationsDenied }
            } catch { settingsMessage = AppStrings.notificationFailed(error.localizedDescription) }
            await refreshSystemSettings()
        }
    }

    func chooseExcludedFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = AppStrings.excludeFolder
        panel.message = AppStrings.exclusionMessage
        if panel.runModal() == .OK, let url = panel.url { excludePath(url.path) }
    }

    func excludePath(_ path: String) {
        guard !isWorking, !isPresentingPrompt else { return }
        preferences.excludedPaths = Array(Set(preferences.excludedPaths + [URL(fileURLWithPath: path).resolvingSymlinksInPath().path])).sorted()
    }

    func revealAudit() {
        guard let directoryURL = auditSession?.directoryURL else { return }
        revealPath(directoryURL.path)
    }

    func reveal(_ candidate: CleanupCandidate) {
        guard let path = candidate.path else { return }
        revealPath(path)
    }

    func reveal(_ item: StagedTrashItem) {
        revealPath(item.path)
    }

    private func revealPath(_ path: String) {
        guard FileManager.default.fileExists(atPath: path) else {
            showProblem(AppStrings.revealUnavailable)
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func openTrash() {
        let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path
        if !NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: trash) {
            showProblem(AppStrings.openTrashUnavailable)
        }
    }

    func openStorageSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.settings.Storage") else { return }
        if !NSWorkspace.shared.open(url) {
            showProblem(AppStrings.storageSettingsUnavailable)
        }
    }
}
