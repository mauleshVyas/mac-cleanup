//
//  ScanControlView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 17/11/2026.
//
import AppKit
import SwiftUI
import XcodeCleanupCore

struct ScanControlView: View {
    let model: CleanupModel
    var body: some View {
        if model.isScanning {
            HStack(spacing: 16) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.scanLifecycle.isCancelling ? AppStrings.scanCancelling : AppStrings.scanStage(model.scanStage))
                        .font(.headline)
                    if let started = model.scanStartedAt {
                        TimelineView(.periodic(from: started, by: 1)) { context in
                            Text(AppStrings.elapsedScan(Int(max(0, context.date.timeIntervalSince(started)))))
                                .font(.caption.monospacedDigit())
                        }
                    }
                    if model.auditSession != nil {
                        Text(AppStrings.previousResults).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(AppStrings.cancelScan, action: model.cancelScan)
                    .disabled(model.scanLifecycle.isCancelling)
            }
            .padding(16).background(.bar)
        } else if let message = model.recheckMessage {
            Text(message).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                .padding(16).background(.bar)
        } else if model.destination != .staged && model.auditSession != nil && !model.isDiscoveryCurrent {
            Label(AppStrings.freshScanRequired, systemImage: "exclamationmark.circle")
                .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                .padding(16).background(.bar)
        }
    }
}

struct ScanGuidanceView: View {
    let model: CleanupModel
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                Text(AppStrings.scanGuidance).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text(AppStrings.scanGuidanceDetail).foregroundStyle(.secondary)
                if model.scanIssues.isEmpty { Text(AppStrings.guidanceEmpty) }
                ForEach(model.scanIssues) { issue in
                    ScanIssueRow(issue: issue, model: model)
                    Divider()
                }
            }
            .padding(24)
        }
    }
}

private struct ScanIssueRow: View {
    let issue: ScanIssue
    let model: CleanupModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(issue.source).font(.headline).textSelection(.enabled)
            Label(AppStrings.blockerTitle(issue.kind), systemImage: "lock.shield").font(.subheadline)
            Text(issue.detail).foregroundStyle(.secondary)
            if let path = issue.path { Text(path).font(.caption).textSelection(.enabled) }
            if issue.canShowAccessSettings { Text(AppStrings.permissionGuidance).font(.caption) }
            HStack {
                if issue.canRecheck {
                    Button(AppStrings.checkAgain) { model.recheck(issue) }
                        .disabled(model.isWorking || model.isPresentingPrompt)
                }
                if let path = issue.path {
                    Button(AppStrings.revealInFinder) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                }
                if issue.canShowRules {
                    Button(issue.kind == "excluded" ? AppStrings.viewExclusions : AppStrings.viewProjectRules) {
                        model.settingsTab = issue.kind == "excluded" ? 3 : 2
                        model.projectSearchText = issue.workspaceID?.split(separator: ":", maxSplits: 1).last.map(String.init) ?? ""
                        if let workspace = model.projectWorkspaces.first(where: { $0.id == issue.workspaceID }) {
                            model.projectSearchText = workspace.name
                        }
                        openSettings()
                    }
                    .disabled(model.isWorking || model.isPresentingPrompt)
                }
                if issue.canShowAccessSettings {
                    Button(AppStrings.openAccessSettings) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}
