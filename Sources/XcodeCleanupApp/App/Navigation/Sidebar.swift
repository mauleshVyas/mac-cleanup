//  Sidebar.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import SwiftUI
import XcodeCleanupCore

struct Sidebar: View {
    let model: CleanupModel
    @Binding var destination: CleanupDestination

    var body: some View {
        List(selection: $destination) {
            SidebarRow(destination: .overview, count: nil)
            SidebarRow(destination: .growth, count: nil)

            Section(AppStrings.cleanupSection) {
                if model.budgetWorkspaceID != nil {
                    SidebarRow(destination: .projectBundles, count: nil)
                }
                SidebarRow(
                    destination: .smartCleanup,
                    count: model.candidates(for: .smartCleanup).count
                )
                SidebarRow(
                    destination: .developer,
                    count: model.candidates(for: .developer).count
                )
                SidebarRow(
                    destination: .caches,
                    count: model.candidates(for: .caches).count
                )
                SidebarRow(
                    destination: .logs,
                    count: model.candidates(for: .logs).count
                )
            }

            Section(AppStrings.inspectSection) {
                SidebarRow(
                    destination: .largeFiles,
                    count: model.candidates(for: .largeFiles).count
                )
                SidebarRow(
                    destination: .applications,
                    count: model.candidates(for: .applications).count
                )
                SidebarRow(
                    destination: .systemData,
                    count: model.systemData?.ranked.count
                )
            }

            Section(AppStrings.safetySection) {
                SidebarRow(destination: .journal, count: model.journal.entries.count)
                SidebarRow(destination: .guidance, count: model.scanIssues.count)
                SidebarRow(
                    destination: .protected,
                    count: model.candidates(for: .protected).count
                )
                SidebarRow(destination: .staged, count: model.verifiedStagedCount)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 8) {
                if model.isWorking {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(model.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .help(model.statusMessage)
            .padding(12)
            .background(.bar)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let outcome = model.lastOutcomeMessage {
                VStack(alignment: .leading, spacing: 8) {
                    Text(outcome).font(.caption)
                    if model.lastCleanupReport != nil {
                        Button(AppStrings.cleanupViewResults, action: model.showLastCleanupReport)
                            .disabled(model.isWorking || model.isPresentingPrompt)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
        }
    }
}

private struct SidebarRow: View {
    let destination: CleanupDestination
    let count: Int?

    var body: some View {
        HStack(spacing: 9) {
            Label(destination.title, systemImage: destination.systemImage)
            Spacer()
            if let count, count > 0 {
                Text(count, format: .number)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .tag(destination)
        .accessibilityElement(children: .combine)
    }
}
