import AppKit
import Foundation
import Observation
import SwiftUI
import XcodeCleanupCore

/// Reads capacity only; polling never starts an audit.
@MainActor
@Observable
final class MenuBarStorage {
    private(set) var freeBytes: UInt64?
    private(set) var totalBytes: UInt64?
    private(set) var updatedAt: Date?
    private let capacityReader: (() -> (UInt64?, UInt64?))?
    @ObservationIgnored private var capacityObserver: ((UInt64?) -> Void)?

    init(capacityReader: (() -> (UInt64?, UInt64?))? = nil) {
        self.capacityReader = capacityReader
        refresh()
    }

    var freeSpaceText: String? {
        freeBytes.map { AppStrings.menuFreeSpace(StorageFormat.bytes($0)) }
    }

    var validFreeBytes: UInt64? {
        guard let freeBytes, totalBytes.map({ $0 > 0 && freeBytes <= $0 }) ?? true else { return nil }
        return freeBytes
    }

    func onCapacitySample(_ observer: @escaping (UInt64?) -> Void) {
        capacityObserver = observer
        observer(validFreeBytes)
    }

    func refresh() {
        (freeBytes, totalBytes) = capacityReader?() ?? VolumeCapacity.read()
        updatedAt = freeBytes == nil ? nil : .now
        capacityObserver?(validFreeBytes)
    }
}

struct StorageStatusMenu: View {
    let model: CleanupModel
    let storage: MenuBarStorage
    let windowID: String

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PopoverCapacity(storage: storage)
            Divider()
            PopoverGrowth(model: model) {
                model.destination = .growth
                showAppWindow()
            }
            Divider()
            PopoverScan(model: model, openReview: showAppWindow)
            Divider()
            PopoverFooter(model: model, openApp: showAppWindow)
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { storage.refresh() }
    }

    private func showAppWindow() {
        dismiss()
        openWindow(id: windowID)
        NSApp.activate()
    }
}

private struct PopoverCapacity: View {
    let storage: MenuBarStorage

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(AppStrings.menuDiskSpace, systemImage: "internaldrive")
                .font(.headline)
            Text(storage.freeBytes.map { AppStrings.menuFreeSpace(StorageFormat.preciseBytes($0)) }
                 ?? AppStrings.menuStorageUnavailable)
                .font(.title2.weight(.semibold))
            if let total = storage.totalBytes, total > 0 {
                Text(AppStrings.menuTotalSpace(StorageFormat.bytes(total)))
                    .font(.callout).foregroundStyle(.secondary)
                if let used = VolumeCapacity.usedBytes(free: storage.freeBytes, total: total) {
                    ProgressView(value: Double(used), total: Double(total))
                        .progressViewStyle(.linear)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PopoverGrowth: View {
    let model: CleanupModel
    let openGrowth: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(AppStrings.menuGrowthTitle).font(.headline)
                Spacer()
                Button(AppStrings.whatGrew, action: openGrowth)
                    .buttonStyle(.link)
                    .disabled(model.isPresentingPrompt)
            }
            switch model.menuPopoverGrowth {
            case let .increase(change, date):
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(change.measurement.label).lineLimit(2)
                        Spacer()
                        Text(AppStrings.sizeDelta(change)).fontWeight(.semibold)
                            .fixedSize()
                    }
                    Text(AppStrings.menuGrowthSince(date)).font(.caption).foregroundStyle(.secondary)
                }
                .help(change.measurement.path)
                .accessibilityElement(children: .combine)
            case .needsBaseline: Text(AppStrings.menuGrowthNeedsBaseline).foregroundStyle(.secondary)
            case .noMatches: Text(AppStrings.menuGrowthNoMatches).foregroundStyle(.secondary)
            case .noIncrease: Text(AppStrings.menuGrowthNoIncrease).foregroundStyle(.secondary)
            }
        }
    }
}

private struct PopoverScan: View {
    let model: CleanupModel
    let openReview: () -> Void

    var body: some View {
        // Schedule the expiry itself, including when the panel is left open.
        let interval = TimeInterval(MenuPopoverScanState.freshnessSeconds)
        TimelineView(.periodic(from: model.scanCompletedAt ?? .now, by: interval)) { _ in
            let state = model.menuPopoverScanState(at: .now)
            VStack(alignment: .leading, spacing: 6) {
                switch state {
                case .missing: Text(model.menuLastAcceptedScanDate == nil ? AppStrings.menuNoScan : AppStrings.menuScanStale)
                case .stale: Text(AppStrings.menuScanStale)
                case .empty: Text(AppStrings.noQuickCandidates)
                case let .ready(bytes): Text(AppStrings.menuSafeEstimateValue(StorageFormat.preciseBytes(bytes))).font(.headline)
                case .busy:
                    HStack {
                        ProgressView().controlSize(.small).accessibilityHidden(true)
                        Text(model.statusMessage)
                    }
                }
                if let last = model.menuLastAcceptedScanDate {
                    Text(AppStrings.scanTimestamp(AppStrings.date(last))).font(.caption).foregroundStyle(.secondary)
                }
                if state.action == .review, model.stagedHistoryError != nil {
                    Text(AppStrings.stagedHistoryPaused).font(.caption)
                }
                if let action = state.action {
                    Button(action == .review ? AppStrings.menuReviewSafe : AppStrings.scanNow) {
                        if model.performMenuPopoverAction(action) { openReview() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isPresentingPrompt || model.savedPreferencesUnreadable
                              || !model.preferences.invalidProjectPolicyIDs.isEmpty
                              || (action == .review && !model.canStartQuickCleanup))
                    .accessibilityHint(action == .review ? AppStrings.menuReviewHint : AppStrings.scanningDetail)
                } else if model.isScanning {
                    Button(AppStrings.cancelScan, action: model.cancelScan)
                        .disabled(model.scanLifecycle.isCancelling)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct PopoverFooter: View {
    let model: CleanupModel
    let openApp: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.scheduleStatusText).font(.caption).foregroundStyle(.secondary)
            if model.preferences.scheduledChecksEnabled {
                Text(AppStrings.nextCheckSummary(model.schedule.nextEligibleCheck))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(AppStrings.menuOpenApp, action: openApp)
                Spacer()
                Menu(AppStrings.menuMore) {
                    if model.preferences.scheduledChecksEnabled {
                        Button(model.isSchedulePaused ? AppStrings.scheduleResume : AppStrings.schedulePause,
                               action: model.toggleSchedulePause)
                    }
                    Button(model.verifiedStagedCount.map(AppStrings.menuStagedItems) ?? AppStrings.staged) {
                        model.destination = .staged
                        openApp()
                    }
                    .disabled(model.isPresentingPrompt)
                    SettingsLink { Text(AppStrings.settings) }
                    Divider()
                    Button(AppStrings.menuQuit) { NSApp.terminate(nil) }
                }
                .fixedSize()
            }
        }
    }
}

struct QuickCleanupButton: View {
    let model: CleanupModel
    let windowID: String

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(AppStrings.quickCleanupAction) {
            model.requestQuickCleanup()
            openWindow(id: windowID)
            NSApp.activate()
        }
        .disabled(!model.canStartQuickCleanup)
    }
}
