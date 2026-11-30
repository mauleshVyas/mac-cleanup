import AppKit
import Foundation
import Observation
import XcodeCleanupCore

@MainActor
@Observable
final class CleanupModel {
    var auditSession: AuditSession?
    var systemData: SystemDataBreakdown?
    var selectedIDs: Set<String> = []
    var stagedItems: [StagedTrashItem]
    let stagedInventory: StagedPresenceInventory
    var destination: CleanupDestination = .overview
    var budgetWorkspaceID: String?
    var pendingBudgetRoute: BudgetAlertRoute?
    var pendingCriticalReview = false
    var criticalReviewNotice: String?
    var pendingReadyRoute: ReadyReviewRoute?
    let readyWatches: ReadyReviewWatches
    let journal: CleanupSessionJournal
    var batchReview: StagedTrashReview?
    var filter: CleanupFilter = .all
    var sort: CandidateSort = .size
    var searchText = ""
    var isWorking = false
    var statusMessage = AppStrings.statusReady
    var errorMessage: String?
    var isShowingError = false
    var presentedReview: CleanupReview?
    var presentedUninstall: ReviewedApplication?
    var uninstallReceipt: AppUninstallReceipt?
    let uninstaller: any ApplicationUninstalling
    var presentedCleanupReport: CleanupRunReport?
    var lastCleanupReport: CleanupRunReport?
    private var retryContext: RetryReviewContext?
    // Non-nil, even when empty, means a cleanup needs one new inventory.
    private var pendingCleanupSelection: Set<CleanupCandidate>?
    private var retiredAuditURL: URL?
    var lastOutcomeMessage: String?
    let storage: MenuBarStorage
    let plannerVolumeDevice: UInt64?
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
    private var postCleanupBaselines: [String: Set<String>] = [:]
    var historyMessage: String?
    var growthBaselineID: String?
    var editingProject: ProjectPolicyDraft?
    var editingGrowthProject: ProjectPolicyDraft?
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
            guard notificationState != oldValue else { return }
            if let data = try? JSONEncoder().encode(notificationState) {
                defaults.set(data, forKey: Self.notificationStateKey)
            }
        }
    }
    private var notificationScan: CleanupNotificationScan?
    private var notificationDeliveryInProgress = false
    private var historyCanSave = true
    private let stagedStoreURL: URL?
    private(set) var stagedHistoryError: String?
    private(set) var savedPreferencesUnreadable = false

    let service: any CleanupOperations
    let notificationDelivery: any StorageNotificationDelivery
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
         uninstaller: any ApplicationUninstalling = ApplicationUninstaller(),
         loadPersistedData: Bool = true, startMonitoring: Bool = true, storage: MenuBarStorage? = nil,
         stagedStoreURL: URL? = nil, plannerVolumeDevice: UInt64? = VolumeCapacity.deviceNumber(),
         inspectStaged: @escaping @Sendable (StagedTrashItem) -> StagedItemPresence = { CleanupService.stagedPresence(of: $0) }) {
        stagedInventory = StagedPresenceInventory(inspect: inspectStaged)
        self.plannerVolumeDevice = plannerVolumeDevice
        self.defaults = defaults
        readyWatches = ReadyReviewWatches(defaults: defaults)
        journal = CleanupSessionJournal(defaults: defaults)
        self.stagedStoreURL = stagedStoreURL ?? (loadPersistedData ? StagedTrashStore.storeURL : nil)
        self.service = service
        self.uninstaller = uninstaller
        self.notificationDelivery = notificationDelivery
        self.storage = storage ?? MenuBarStorage()
        stagedItems = []
        let loadedPreferences: CleanupPreferences
        if let data = defaults.data(forKey: Self.preferencesKey),
           let saved = try? JSONDecoder().decode(CleanupPreferences.self, from: data) {
            loadedPreferences = saved.normalized
        } else {
            loadedPreferences = CleanupPreferences()
            savedPreferencesUnreadable = defaults.object(forKey: Self.preferencesKey) != nil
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
        reloadStagedHistory()
        self.storage.onCapacitySample { [weak self] bytes in self?.notificationState.observeFreeSpace(bytes) }
        if startMonitoring { monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30), tolerance: .seconds(5)) }
                catch { return }
                await self?.monitorTick()
            }
        } }
    }

    deinit { monitorTask?.cancel(); scanTask?.cancel() }

    var isPresentingPrompt: Bool {
        presentedCleanupReport != nil || hasBlockingPrompt
    }

    private var hasBlockingPrompt: Bool {
        presentedReview != nil || presentedStagedReview != nil || restoringItem != nil || batchReview != nil
            || presentedUninstall != nil || isShowingError || editingProject != nil || editingGrowthProject != nil
    }

    var canStartQuickCleanup: Bool {
        !isWorking && !isPresentingPrompt && stagedHistoryError == nil && !savedPreferencesUnreadable
            && preferences.invalidProjectPolicyIDs.isEmpty
    }

    var freeBytes: UInt64? { storage.freeBytes }
    var totalBytes: UInt64? { storage.totalBytes }
    var scanTimestampText: String {
        guard let scanCompletedAt else { return AppStrings.menuNoScan }
        return AppStrings.scanTimestamp(scanCompletedAt.formatted(date: .abbreviated, time: .shortened))
    }
    var isDiscoveryCurrent: Bool {
        scanLifecycle.hasCurrentResults && !savedPreferencesUnreadable && preferences.invalidProjectPolicyIDs.isEmpty
            && scannedPreferences?.hasSameDiscoveryPolicy(as: preferences) == true
    }

    func canReuseRecentAudit(at now: Date = .now) -> Bool {
        guard isDiscoveryCurrent, let lastScanCompletedAt, let scanCompletedAt else { return false }
        let age = now.timeIntervalSince(scanCompletedAt)
        return age >= 0 && age < Double(MenuPopoverScanState.freshnessSeconds)
            && lastScanCompletedAt.duration(to: .now) < .seconds(MenuPopoverScanState.freshnessSeconds)
    }

    func scan() {
        runScan(forQuickCleanup: false)
    }

    func requestQuickCleanup(scanIfNeeded: Bool = true) {
        guard canStartQuickCleanup else { return }
        let reuse = canReuseRecentAudit()
        guard reuse || scanIfNeeded else { return }
        destination = .smartCleanup
        searchText = ""
        filter = .all

        // Audit classifications get stale. Only reuse a very recent scan; the
        // apply engine will still revalidate every path before moving it.
        if reuse {
            presentQuickReview()
        } else {
            runScan(forQuickCleanup: true)
        }
    }

    func scanPreservingSelection() {
        runScan(forQuickCleanup: false, preserveSelection: true)
    }

    func runScan(forQuickCleanup: Bool, scheduled: Bool = false, preserveSelection: Bool = false,
                 recovering: RetryReviewContext? = nil, readyID: UUID? = nil, postCleanup: Bool = false,
                 forCriticalReview: Bool = false) {
        // A receipt is historical, so a read-only refresh may run underneath it.
        // Never allow this exception for a scan that can navigate or open a review.
        let canScanUnderReceipt = postCleanup && pendingCleanupSelection != nil &&
            !forQuickCleanup && !scheduled && recovering == nil && readyID == nil && !forCriticalReview
        guard !isWorking, !hasBlockingPrompt, presentedCleanupReport == nil || canScanUnderReceipt else { return }
        guard !savedPreferencesUnreadable else { statusMessage = AppStrings.preferencesPaused; return }
        guard preferences.invalidProjectPolicyIDs.isEmpty else {
            statusMessage = AppStrings.invalidProjectRules
            return
        }
        guard let runID = scanLifecycle.begin() else { return }
        let retainedSelection = pendingCleanupSelection.map { selection in
            selection.filter { selectedIDs.contains($0.id) }
        } ?? (forQuickCleanup || preserveSelection || destination == .projectBundles ? Set(selectedCandidates) : [])
        pendingCleanupSelection = nil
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
                guard session.auditURL != retiredAuditURL else {
                    recheckMessage = AppStrings.cleanupStaleAudit
                    statusMessage = AppStrings.scanFailed
                    schedule.deferred(at: .now, reason: AppStrings.cleanupStaleAudit)
                    return
                }
                retiredAuditURL = nil
                auditSession = session
                systemData = SystemDataBreakdown(payload: session.payload)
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
                if forCriticalReview { finishCriticalSpaceReview() }
                if let recovering { finishRecovery(recovering, session: session) }
                if let readyID { finishReadyReview(readyID, session: session) }
                if scheduled {
                    backgroundCheckMessage = AppStrings.backgroundCheckComplete(scanTimestampText)
                    await checkReadyWatches(in: session)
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
                } else if postCleanup, presentedCleanupReport != nil {
                    recheckMessage = AppStrings.cleanupRefreshFailed(error.localizedDescription)
                    statusMessage = AppStrings.scanFailed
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
        guard !isWorking, !isPresentingPrompt, !savedPreferencesUnreadable, issue.canRecheck,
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
        presentCandidateAction()
    }

    func presentCandidateAction(on row: CleanupCandidate? = nil, permanently: Bool = false) {
        guard !isWorking, !isPresentingPrompt, let auditSession else { return }
        if let stagedHistoryError { showProblem(stagedHistoryError); return }
        guard isDiscoveryCurrent else { showProblem(AppStrings.freshScanRequired); return }
        if let row {
            guard row.isActionable, candidates.filter({ $0.id == row.id }) == [row] else { return }
        }
        if let row, !selectedIDs.contains(row.id) {
            presentedReview = CleanupReview(auditURL: auditSession.auditURL, candidates: [row],
                scope: .row, requestsPermanentReview: permanently)
        } else {
            let targets = selectedCandidates
            guard Set(targets.map(\.id)) == selectedIDs else { return }
            presentedReview = CleanupReview(auditURL: auditSession.auditURL, candidates: targets,
                scope: .selection, requestsPermanentReview: permanently)
        }
    }

    private func reviewCandidates(_ review: CleanupReview) -> [CleanupCandidate] {
        switch review.scope {
        case .recommended: return candidates.filter(\.isRecommended)
        case .selection:
            let targets = selectedCandidates
            return Set(targets.map(\.id)) == selectedIDs ? targets : []
        case .row: return candidates.filter { $0.id == review.candidates.first?.id }
        case .spaceGoal(let target): return freeSpacePlan(target: target).suggested
        case .criticalSpace:
            return canReuseRecentAudit() ? freeSpacePlan(target: CleanupNotificationPolicy.criticalSpaceBytes).suggested : []
        case .recovered:
            let byID = Dictionary(grouping: candidates, by: \.id)
            return review.candidates.compactMap { row in
                guard let hits = byID[row.id], hits.count == 1, hits.first?.isRecommended == true else { return nil }
                return hits.first
            }
        case .projectBundles(let id):
            let chosen = Set(review.candidates.map(\.id))
            return scopedTestBundles(id).filter { chosen.contains($0.id) }
        }
    }

    func isCurrent(_ review: CleanupReview) -> Bool {
        !isWorking && stagedHistoryError == nil && isDiscoveryCurrent && review.matches(auditURL: auditSession?.auditURL, candidates: reviewCandidates(review))
    }

    func applyReviewedSelection(_ review: CleanupReview, checkedIDs: Set<String>, allowIrreversible: Bool) -> Bool {
        guard review.scope != .criticalSpace else { return false }
        if case .spaceGoal = review.scope, presentedReview?.id == review.id { storage.refresh() }
        return startReviewedCleanup(review, allowIrreversible: allowIrreversible, checkedIDs: checkedIDs)
    }

    func applyCriticalSelection(_ review: CleanupReview, checkedIDs: Set<String>, permanently: Bool) -> Bool {
        guard let shown = presentedReview, shown.id == review.id, shown.scope == .criticalSpace else { return false }
        storage.refresh()
        return startReviewedCleanup(shown, allowIrreversible: false, checkedIDs: checkedIDs, permanently: permanently)
    }

    private func startReviewedCleanup(_ shown: CleanupReview, allowIrreversible: Bool,
                                      checkedIDs: Set<String>, permanently: Bool = false) -> Bool {
        guard !isWorking, stagedHistoryError == nil, isDiscoveryCurrent, presentedReview?.id == shown.id, let auditSession,
              shown.matches(auditURL: auditSession.auditURL, candidates: reviewCandidates(shown)),
              let review = shown.checkedItems(checkedIDs, requestPermanentReview: permanently),
              allowIrreversible == !review.irreversibleCandidates.isEmpty,
              let ids = review.approvedIDs(auditURL: auditSession.auditURL, candidates: review.candidates, allowIrreversible: allowIrreversible),
              canReadReceiptsBeforeMutation() else { return false }
        let reviewedPolicy = preferences
        let priorProject: String?
        switch review.scope {
        case .projectBundles(let project): priorProject = project
        case .recovered: priorProject = retryContext?.projectID
        default: priorProject = nil
        }
        retryContext = nil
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
                let touched = Self.movedWorkspacePaths(in: auditSession.payload, reviewed: review.candidates, result: outcome.result)
                if !touched.isEmpty {
                    postCleanupBaselines[auditSession.payload.host + "|" + auditSession.payload.home, default: []].formUnion(touched)
                }
                let existingPaths = Set(stagedItems.map(\.path))
                stagedItems = StagedTrashStore.merging(stagedItems, with: outcome.stagedItems)
                var warnings = [outcome.trackingWarning, outcome.stagedItems.isEmpty ? nil : saveStagedItems()].compactMap { $0 }
                selectedIDs.subtract(ids)
                let next = review.permanentHandoff(outcome: outcome, warnings: warnings)
                    .flatMap { existingPaths.isDisjoint(with: $0.items.map(\.path)) && $0.matches(currentItems: stagedItems)
                        && stagedInventory.recheck($0.items) ? $0 : nil }
                if review.requestsPermanentReview && next == nil { warnings.append(AppStrings.permanentHandoffStopped) }
                let report = CleanupRunReport(result: outcome.result, approved: review.candidates, warnings: warnings)
                journal.record(report, kind: .cleanup, tracked: outcome.stagedItems)
                lastCleanupReport = report
                if warnings.isEmpty {
                    readyWatches.prepare(report: report, approved: review.candidates, result: outcome.result,
                                         payload: auditSession.payload, policy: reviewedPolicy)
                    rememberUnfinished(report: report, review: review, result: outcome.result, payload: auditSession.payload,
                                       policy: reviewedPolicy, project: priorProject)
                }
                if let next {
                    if review.scope != .criticalSpace { destination = .staged }
                    presentedStagedReview = next
                } else {
                    presentedCleanupReport = report
                }
                lastOutcomeMessage = report.summary
                statusMessage = report.title
                isWorking = false
                storage.refresh()
                if !report.moved.isEmpty || !report.deleted.isEmpty {
                    retireCleanupInventory()
                    resumeCleanupRefresh()
                }
            } catch {
                journal.recordUnconfirmed(kind: .cleanup, count: review.candidates.count)
                retireCleanupInventory()
                finishCleanup(summary: nil, problems: [error.localizedDescription])
            }
        }
        return true
    }

    var selectedStagedItems: [StagedTrashItem] {
        stagedItems.filter { selectedStagedIDs.contains($0.id) }
    }

    func presentStagedDeletion() {
        presentStagedDeletion(for: selectedStagedActionItems)
    }

    func deleteStagedPermanently(_ review: StagedTrashReview, checkedIDs: Set<String>) -> Bool {
        guard !isWorking, stagedHistoryError == nil, let shown = presentedStagedReview, shown.id == review.id,
              let reviewedItems = shown.checkedItems(checkedIDs)?.approvedItems(currentItems: stagedItems),
              canReadReceiptsBeforeMutation(), stagedInventory.recheck(reviewedItems) else { return false }
        invalidateDiscovery()
        presentedStagedReview = nil
        isWorking = true
        errorMessage = nil
        lastOutcomeMessage = nil
        lastCleanupReport = nil
        statusMessage = AppStrings.deletingStaged
        cleanupTask = Task { [self] in
            defer { cleanupTask = nil }
            do {
                let result = try await service.permanentlyDelete(reviewedItems)
                let gone = Set(result.deletedPaths + result.missingPaths)
                stagedItems.removeAll { gone.contains($0.path) }
                selectedStagedIDs.subtract(gone)
                let report = CleanupRunReport(deletion: result, reviewed: reviewedItems,
                                              warnings: [saveStagedItems()].compactMap { $0 })
                journal.record(report, kind: .permanent)
                lastCleanupReport = report
                lastOutcomeMessage = report.summary
                statusMessage = report.title
                isWorking = false
                storage.refresh()
                presentedCleanupReport = report
                if !gone.isEmpty { retireCleanupInventory() }
                resumeCleanupRefresh()
            } catch {
                journal.recordUnconfirmed(kind: .permanent, count: reviewedItems.count)
                retireCleanupInventory()
                finishCleanup(summary: nil, problems: [error.localizedDescription])
            }
        }
        return true
    }

    func presentRestore(_ item: StagedTrashItem) {
        guard canOpenStagedActions, item.originalPath != nil, stagedItems.filter({ $0.id == item.id }) == [item],
              stagedInventory.recheck([item]) else { return }
        restoringItem = item
    }

    func restoreReviewedItem(_ item: StagedTrashItem) -> Bool {
        guard !isWorking, stagedHistoryError == nil, restoringItem == item,
              stagedItems.filter({ $0.id == item.id }) == [item], canReadReceiptsBeforeMutation(),
              stagedInventory.recheck([item]) else { return false }
        invalidateDiscovery()
        restoringItem = nil
        isWorking = true
        errorMessage = nil
        lastOutcomeMessage = nil
        lastCleanupReport = nil
        statusMessage = AppStrings.restoring
        storage.refresh()
        let before = freeBytes
        cleanupTask = Task {
            defer { cleanupTask = nil }
            do {
                let result = try await service.restore(item)
                stagedItems.removeAll { $0 == item }
                selectedStagedIDs.remove(item.id)
                let problems = [saveStagedItems()].compactMap { $0 }
                storage.refresh()
                journal.recordRestore(count: 1, unfinished: 0, before: before, after: freeBytes, partial: !problems.isEmpty)
                finishCleanup(summary: AppStrings.restored(result.restoredPath), problems: problems)
            } catch {
                storage.refresh()
                journal.recordRestore(count: 0, unfinished: 1, before: before, after: freeBytes, partial: true)
                finishCleanup(summary: nil, problems: [error.localizedDescription])
            }
        }
        return true
    }

    func reloadStagedHistory() {
        guard !isWorking, !isPresentingPrompt, let stagedStoreURL else { return }
        do {
            stagedItems = try StagedTrashStore.load(from: stagedStoreURL)
            selectedStagedIDs.formIntersection(stagedItems.map(\.id))
            stagedHistoryError = nil
        } catch {
            stagedHistoryError = AppStrings.stagedLoadFailed(stagedStoreURL.path, error.localizedDescription)
        }
    }

    /// Compare the exact reviewed receipts, including the persisted copies if present.
    func matchesSavedReceipts(_ review: StagedTrashReview) -> Bool {
        guard review.matches(currentItems: stagedItems) else { return false }
        guard let stagedStoreURL else { return true }
        guard let saved = try? StagedTrashStore.load(from: stagedStoreURL),
              let canonical = try? StagedTrashStore.persistedForm(review.items),
              let proof = StagedTrashReview(items: canonical) else { return false }
        return proof.matches(currentItems: saved)
    }

    func runRestoreTask(status: String, _ work: @escaping @MainActor () async -> Void) {
        isWorking = true
        statusMessage = status
        cleanupTask = Task {
            defer { isWorking = false; cleanupTask = nil }
            await work()
        }
    }

    /// Preserve unrelated receipts that changed while a group restore ran.
    func forgetRestored(_ confirmed: [StagedTrashItem]) throws {
        guard !confirmed.isEmpty else { return }
        let current = try stagedStoreURL.map { try StagedTrashStore.load(from: $0) } ?? stagedItems
        let removed = try stagedStoreURL == nil ? confirmed : StagedTrashStore.persistedForm(confirmed)
        let remaining = current.filter { !removed.contains($0) }
        if let stagedStoreURL { try StagedTrashStore.save(remaining, to: stagedStoreURL) }
        stagedItems = remaining
        selectedStagedIDs.formIntersection(remaining.map(\.id))
        invalidateDiscovery()
    }

    /// Catch a receipt file becoming unreadable after the review opened.
    private func canReadReceiptsBeforeMutation() -> Bool {
        guard let stagedStoreURL else { return true }
        do {
            _ = try StagedTrashStore.load(from: stagedStoreURL)
            return true
        } catch {
            stagedHistoryError = AppStrings.stagedLoadFailed(stagedStoreURL.path, error.localizedDescription)
            presentedReview = nil
            presentedStagedReview = nil
            restoringItem = nil
            return false
        }
    }

    private func saveStagedItems() -> String? {
        guard let stagedStoreURL else { return nil }
        do {
            try StagedTrashStore.save(stagedItems, to: stagedStoreURL)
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

    func showProblem(_ message: String) {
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
        scanPreservingSelection()
    }

    func canReviewUnfinished(_ report: CleanupRunReport) -> Bool {
        guard let context = retryContext else { return false }
        return context.reportID == report.id && context.policy.hasSameDiscoveryPolicy(as: preferences)
    }

    func rememberUnfinished(report: CleanupRunReport, review: CleanupReview, result: ApplyResult,
                            payload: AuditPayload, policy: CleanupPreferences, project: String?) {
        // A capacity-driven plan must recalculate its target rather than resurrect old suggestions.
        if case .spaceGoal = review.scope { retryContext = nil; return }
        if review.scope == .criticalSpace { retryContext = nil; return }
        retryContext = CleanupRetrySelection(approved: review.candidates, result: result).map {
            RetryReviewContext(reportID: report.id, previousAudit: review.auditURL,
                               home: payload.home, host: payload.host, policy: policy,
                               previousCount: review.candidates.count, projectID: project, draft: $0)
        }
    }

    func rescanForUnfinished(_ report: CleanupRunReport) {
        guard !isWorking, presentedCleanupReport?.id == report.id, canReviewUnfinished(report),
              let context = retryContext else { return }
        presentedCleanupReport = nil
        runScan(forQuickCleanup: false, preserveSelection: true, recovering: context)
    }

    private func finishRecovery(_ context: RetryReviewContext, session: AuditSession) {
        guard !isPresentingPrompt, lastCleanupReport?.id == context.reportID,
              session.auditURL != context.previousAudit, session.payload.host == context.host,
              session.payload.home == context.home, context.policy.hasSameDiscoveryPolicy(as: preferences) else {
            statusMessage = AppStrings.recoveryUnavailable
            return
        }
        var rows = context.draft.unchanged(in: candidates)
        if let project = context.projectID {
            let allowed = Set(scopedTestBundles(project))
            rows = rows.filter(allowed.contains)
        }
        guard let review = CleanupReview(auditURL: session.auditURL, candidates: rows,
                                         scope: .recovered(previousCount: context.previousCount)) else {
            statusMessage = AppStrings.recoveryEmpty
            return
        }
        presentedReview = review
    }

    private func retireCleanupInventory() {
        if let session = auditSession { retiredAuditURL = session.auditURL }
        if pendingCleanupSelection == nil { pendingCleanupSelection = Set(selectedCandidates) }
        auditSession = nil
        scanCompletedAt = nil
        systemData = nil
        scanIssues = []
        recheckMessage = nil
    }

    func resumeCleanupRefresh() {
        guard pendingCleanupSelection != nil else { return }
        runScan(forQuickCleanup: false, postCleanup: true)
    }

    func invalidateAfterAppMove() {
        invalidateDiscovery()
        retireCleanupInventory()
    }

    private func preferencesDidChange(from old: CleanupPreferences) {
        guard !savedPreferencesUnreadable else { return }
        if let data = try? JSONEncoder().encode(preferences.normalized) {
            defaults.set(data, forKey: Self.preferencesKey)
        }
        if !old.hasSameDiscoveryPolicy(as: preferences) {
            invalidateDiscovery()
            presentedReview = nil
            presentedUninstall = nil
            selectedIDs = []
            statusMessage = AppStrings.policyChanged
        }
        if old.checkIntervalHours != preferences.checkIntervalHours || old.scheduledChecksEnabled != preferences.scheduledChecksEnabled {
            schedule.reconfigure(at: .now, intervalHours: preferences.normalized.checkIntervalHours)
        }
    }

    /// The normal settings UI stays locked until the saved rules decode or the
    /// user explicitly confirms replacement. Do not rewrite damaged data on launch.
    func retrySavedPreferences() {
        guard savedPreferencesUnreadable, let data = defaults.data(forKey: Self.preferencesKey),
              let repaired = try? JSONDecoder().decode(CleanupPreferences.self, from: data) else { return }
        savedPreferencesUnreadable = false
        preferences = repaired.normalized
        statusMessage = AppStrings.statusReady
    }

    func resetUnreadablePreferences() {
        guard savedPreferencesUnreadable else { return }
        if let original = defaults.object(forKey: Self.preferencesKey) {
            defaults.set(original, forKey: Self.preferencesKey + ".beforeReset")
        }
        savedPreferencesUnreadable = false
        preferences = CleanupPreferences()
        statusMessage = AppStrings.statusReady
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
        if savedPreferencesUnreadable { return AppStrings.preferencesPaused }
        if !preferences.invalidProjectPolicyIDs.isEmpty { return AppStrings.invalidProjectRules }
        return AppStrings.scheduleStatus(schedulingStatus, retrying: schedule.failureReason != nil)
    }

    var isSchedulePaused: Bool { (schedule.pausedUntil ?? .distantPast) > scheduleNow }

    func toggleSchedulePause() {
        scheduleNow = .now
        if isSchedulePaused { schedule.resume() } else { schedule.pause(at: scheduleNow) }
    }

    private func recordHistory(_ session: AuditSession) {
        let scope = session.payload.host + "|" + session.payload.home
        let markers = postCleanupBaselines.removeValue(forKey: scope)
        guard let measurements = session.payload.storageMeasurements else { return }
        history.record(StorageSnapshot(id: session.directoryURL.lastPathComponent, date: .now,
                                       scope: scope, measurements: measurements, postCleanupWorkspacePaths: markers))
        if !comparisonBaselines.contains(where: { $0.id == growthBaselineID }) {
            growthBaselineID = comparisonBaselines.first?.id
        }
        guard historyCanSave else { return }
        do { try history.save(); historyMessage = nil }
        catch { historyMessage = AppStrings.historySaveFailed(error.localizedDescription) }
    }

    private func notificationDecisions() -> [CleanupNotificationDecision] {
        CleanupNotificationPolicy.decisions(preferences: preferences, state: notificationState,
            freeBytes: storage.validFreeBytes, scan: isDiscoveryCurrent ? notificationScan : nil,
            now: .now, calendar: .current)
    }

    func previewNotifications() {
        let decisions = notificationDecisions()
        notificationPreview = decisions.isEmpty ? AppStrings.noNotificationDue
            : AppStrings.previewOnly + "\n\n" + decisions.prefix(5).map {
                AppStrings.notificationTitle($0.kind) + "\n" + notificationBody($0)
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
                let route: StorageAlertRoute? = decision.kind == .criticalSpace ? .criticalSpace
                    : BudgetAlertRoute(decision.workspaceID).map(StorageAlertRoute.budget)
                try await notificationDelivery.send(id: "mac-cleanup." + decision.id,
                    title: AppStrings.notificationTitle(decision.kind), body: notificationBody(decision), route: route)
                notificationState.recordSuccessfulDelivery(decision, at: .now)
            } catch { settingsMessage = AppStrings.notificationFailed(error.localizedDescription) }
        }
    }

    private func notificationBody(_ decision: CleanupNotificationDecision) -> String {
        decision.kind == .criticalSpace ? criticalBannerBody() : AppStrings.notificationBody(decision)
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

    func revealMeasurement(_ row: StorageMeasurement) {
        guard systemData?.ranked.contains(row) == true else { return }
        revealPath(row.path)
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
