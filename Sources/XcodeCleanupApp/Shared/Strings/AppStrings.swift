enum AppStrings {
    static let appName = "Mac Cleanup"
    static let subtitle = "See what is using space, clean what can be rebuilt, and keep personal data protected."
    static let overview = "Overview"
    static let smartCleanup = "Smart Cleanup"
    static let developer = "Developer"
    static let caches = "Caches & Installers"
    static let logs = "Logs"
    static let largeFiles = "Large Files"
    static let applications = "Applications"
    static let systemData = "System Data"
    static let protected = "Protected"
    static let staged = "Staged in Trash"
    static let cleanupSection = "Cleanup"
    static let inspectSection = "Inspect"
    static let safetySection = "Safety"

    static let scanNow = "Scan Now"
    static let rescan = "Rescan"
    static let scanning = "Scanning Your Mac…"
    static let scanningDetail = "Measuring known cleanup locations without changing anything."
    static let selectSafe = "Select Safe Cleanup"
    static let selectRecommended = "Select Safe"
    static let selectAll = "Select All"
    static let clearSelection = "Clear Selection"
    static let reviewCleanup = "Review Cleanup"
    static let quickCleanupTitle = "Quick Cleanup"
    static let quickCleanupAction = "Quick Cleanup…"
    static let quickReviewMessage = "Nothing has changed. Only rebuildable items are included. Review them before moving anything to Trash."
    static let moveSafeToTrash = "Move Safe Items to Trash"
    static let noQuickCandidates = "No safe items found"
    static let noQuickCandidatesDetail = "The current scan found nothing eligible for Quick Cleanup. Other findings are still available to inspect."
    static let menuStorageUnavailable = "Free space unavailable"
    static let menuNoScan = "No completed scan yet"
    static let menuOpenApp = "Open Mac Cleanup"
    static let menuQuit = "Quit Mac Cleanup"
    static let moveToTrash = "Move Selected to Trash"
    static let reviewTrashSection = "Move to Trash"
    static let reviewSimulatorSection = "Permanently Delete Simulator Data"
    static let confirmSimulatorDeletion = "Confirm Simulator Deletion…"
    static let moveAndDeleteSimulatorData = "Move to Trash and Delete Simulator Data"
    static let backToSelection = "Back to Selection"
    static let deleteStaged = "Permanently Delete All Staged Items…"
    static let deletePermanently = "Permanently Delete Reviewed Items"
    static let revealAudit = "Reveal Audit"
    static let revealInFinder = "Reveal in Finder"
    static let openStorageSettings = "Open Storage Settings"
    static let openTrash = "Open Trash"
    static let cleanupError = "Action Couldn’t Finish"
    static let unknownError = "Unknown error"
    static let okay = "OK"
    static let searchCandidates = "Search results"
    static let freeSpace = "Free"
    static let usedSpace = "Used"
    static let safeToClean = "Safe to Clean"
    static let selected = "Selected"
    static let needsReview = "Needs Review"
    static let protectedSpace = "Protected"
    static let topOpportunities = "Top Opportunities"
    static let cleanupCategories = "Explore Storage"
    static let scanSummary = "Scan Summary"
    static let storage = "Macintosh HD"
    static let sortBy = "Sort By"
    static let sortWithinCategories = "Sort items within each category. Categories are shown by total size."
    static let filterBy = "Filter"
    static let detailsExpanded = "Expanded"
    static let detailsCollapsed = "Collapsed"
    static let whyProtected = "Why this is protected"
    static let regenerationCost = "What happens after cleanup"
    static let evidence = "Safety checks"
    static let path = "Location"
    static let simulatorID = "Simulator ID"
    static let simulatorDeviceSet = "Simulator device set"
    static let item = "item"
    static let items = "items"

    static let noAuditTitle = "Ready for a safe scan"
    static let noAuditMessage = "The scan is read-only. You will see exact sizes and safety details before anything can move."
    static let noMatchesTitle = "Nothing matches this view"
    static let noMatchesMessage = "Try another filter or search term."
    static let noFindingsTitle = "No results in this category"
    static let noFindingsMessage = "The current scan didn’t find anything here."
    static let smartCleanTitle = "Safe to rebuild"
    static let smartCleanMessage = "Only known regenerable data from inactive tools appears here. Personal files and app data are excluded."
    static let protectedTitle = "Visible, never auto-selected"
    static let protectedMessage = "These items explain storage use or need a dedicated app to manage them. Mac Cleanup will not delete them."
    static let largeFilesTitle = "Find the biggest files quickly"
    static let largeFilesMessage = "Large personal files are inspection-only. Reveal one in Finder before deciding what to do."
    static let systemDataTitle = "Understand “System Data”"
    static let systemDataMessage = "macOS groups app support, local copies, backups, caches, snapshots, and restricted files into broad categories. This view shows what can be measured without pretending all of it is safe to remove."
    static let stagedTitle = "Recoverable cleanup history"
    static let stagedHistoryUnavailable = "Trash history unavailable"
    static let preferencesUnavailable = "Saved settings couldn’t be read"
    static let preferencesPaused = "Scans are paused because your saved cleanup rules couldn’t be read."
    static let preferencesRecoveryDetail = "Your saved settings haven’t been replaced. If you restore them from backup, retry here. You can also start over with default cleanup rules."
    static let preferencesRetryFailed = "The saved settings still couldn’t be read. Restore them from backup and retry, or reset them to defaults."
    static let retrySettings = "Retry Saved Settings"
    static let resetSettings = "Reset Cleanup Settings"
    static let confirmSettingsReset = "Replace saved cleanup settings?"
    static let settingsResetDetail = "This resets exclusions, project rules, scheduled checks, and notification preferences. Review your rules before cleaning again. Resetting does not clean any files."
    static let stagedHistoryPaused = "Cleanup is paused because Trash history couldn’t be read."
    static let retryTrashHistory = "Retry Trash History"
    static func stagedLoadFailed(_ path: String, _ error: String) -> String {
        "Your files and the existing history have not been changed. Check access to \(path) or restore a backup of that file, then retry. \(error)"
    }
    static let stagedMessage = "Items moved by this app stay in Trash until you permanently delete them. Exact file identity is checked again first."
    static let noStagedTitle = "Nothing staged by this app"
    static let noStagedMessage = "Cleanup items first move to Trash so you can verify the result before reclaiming physical space."
    static let reviewOnlyMessage = "Nothing has changed. Check the items below before choosing what to do."
    static let reviewTrashMessage = "You can move these items out of Trash using Finder. They still use disk space until they are permanently deleted."
    static let reviewSimulatorMessage = "These items do not go to Trash. The deletion cannot be undone."
    static let reviewChangedMessage = "The scan or selection changed. Go back and review the current selection before continuing."
    static let simulatorDeleteTitle = "Permanently delete the reviewed simulator data?"
    static let permanentDeleteTitle = "Permanently delete staged items?"
    static let permanentDeleteMessage = "This cannot be undone. Only exact items staged by this app and still matching their original identities will be deleted."
    static let cancel = "Cancel"
    static let statusReady = "Ready"
    static let scanFailed = "Scan failed"
    static let applyingSelection = "Revalidating and applying the reviewed cleanup…"
    static let deletingStaged = "Revalidating and permanently deleting staged items…"
    static let cleanupInProgressTitle = "Cleanup is still in progress"
    static let cleanupInProgressMessage = "Wait for the current move or permanent deletion to finish before quitting, so the cleanup record stays complete."
    static let apfsNote = "Logical sizes can overlap on APFS. Actual free space is measured after deletion."
    static let permissionNote = "Restricted folders remain visible as scan limits unless Full Disk Access is granted."
    static let revealUnavailable = "This location couldn’t be found or opened. Scan again to check for changes."
    static let openTrashUnavailable = "Finder couldn’t open Trash. You can open it from the Dock."
    static let storageSettingsUnavailable = "System Settings couldn’t open Storage. Go to System Settings → General → Storage."

    static func scanComplete(_ count: Int) -> String {
        "Scan complete — \(count) results"
    }

    static func menuFreeSpace(_ size: String) -> String {
        "\(size) free"
    }

    static func menuDiskAccessibility(_ space: String) -> String {
        "\(appName), \(space)"
    }

    static func menuSafeEstimate(_ size: String) -> String {
        "Safe candidates from last scan: \(size)"
    }

    static func menuStagedItems(_ count: Int) -> String {
        "\(staged) (\(count))"
    }

    static func cleanupOutcome(moved: Int, deleted: Int) -> String {
        let movedText = "Moved to Trash: \(resultsCount(moved))."
        let deletedText = "Simulator data permanently deleted: \(resultsCount(deleted))."
        if deleted == 0 { return movedText }
        return moved == 0 ? deletedText : "\(movedText) \(deletedText)"
    }

    static func permanentOutcome(deleted: Int, missing: Int, recovered: String) -> String {
        let outcome = "Permanently deleted: \(resultsCount(deleted)). Observed free-space change: \(recovered). Other disk activity can affect this reading."
        return missing == 0 ? outcome : "\(outcome) Already absent: \(resultsCount(missing))."
    }

    static func stagedSaveFailed(_ error: String) -> String {
        "Trash history couldn’t be saved. Check Finder or the audit folder before retrying. \(error)"
    }

    static func reviewSelectionHelp(_ count: Int) -> String {
        "Review all \(resultsCount(count)) selected across categories. Nothing changes until you confirm."
    }

    static func detailsFor(_ label: String) -> String {
        "Details for \(label)"
    }

    static func reviewSummary(itemCount: Int, size: String) -> String {
        "\(resultsCount(itemCount)) · \(size)"
    }

    static func simulatorConfirmation(simulatorCount: Int, trashCount: Int) -> String {
        let deletion = "Simulator data to permanently delete: \(resultsCount(simulatorCount))."
        return trashCount > 0
            ? "\(deletion) The remaining selection (\(resultsCount(trashCount))) will move to Trash."
            : deletion
    }

    static func stagedConfirmation(count: Int, size: String) -> String {
        "\(reviewSummary(itemCount: count, size: size)) reviewed. \(permanentDeleteMessage)"
    }

    static func stagedCount(_ count: Int) -> String {
        "\(count) staged"
    }

    static func resultsCount(_ count: Int) -> String {
        "\(count) \(count == 1 ? item : items)"
    }

    static func candidateAccessibilityLabel(label: String, size: String, risk: String) -> String {
        "\(label), \(size), \(risk)"
    }

    static let selectCandidateHint = "Selects this exact cleanup candidate"
    static let protectedCandidateHint = "Protected and unavailable for cleanup"
    static let selectAllHelp = "Add the actionable results shown by the current search and filter. Other selections stay selected."
    static let selectVisibleSafeHelp = "Add only safe results shown by the current search and filter. Other selections stay selected."
    static let safeSelectionHelp = "Replace your selection with only known regenerable data from inactive apps and tools."
}
