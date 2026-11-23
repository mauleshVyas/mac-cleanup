//  OverviewView.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import SwiftUI
import XcodeCleanupCore

struct OverviewView: View {
    let model: CleanupModel
    let reviewCleanup: () -> Void

    private let columns = [
        GridItem(.adaptive(minimum: 210), spacing: 14)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                hero
                metrics

                GroupBox(AppStrings.scheduledChecks) {
                    ScheduleStatusView(model: model)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                Button(AppStrings.whatGrew) { model.destination = .growth }
                Button(AppStrings.scanGuidance) { model.destination = .guidance }

                if !model.topOpportunities.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(AppStrings.topOpportunities)
                            .font(.title2.bold())
                        ForEach(model.topOpportunities) { candidate in
                            CandidateRow(
                                candidate: candidate,
                                isSelected: model.selectedIDs.contains(candidate.id),
                                isWorking: model.isWorking || !model.isDiscoveryCurrent,
                                toggle: { model.toggleSelection(candidate) },
                                reveal: { model.reveal(candidate) },
                                exclude: { if let path = candidate.path { model.excludePath(path) } },
                                guidance: { model.destination = .guidance }
                            )
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text(AppStrings.cleanupCategories)
                        .font(.title2.bold())
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                        ForEach([
                            CleanupDestination.developer,
                            .caches,
                            .logs,
                            .largeFiles,
                            .applications,
                            .systemData
                        ]) { destination in
                            CategoryCard(
                                destination: destination,
                                count: model.candidates(for: destination).count,
                                bytes: model.bytes(for: destination)
                            ) {
                                model.destination = destination
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle")
                        Text(AppStrings.apfsNote)
                        Spacer()
                        Button(AppStrings.openStorageSettings) { model.openStorageSettings() }
                        Button(AppStrings.revealAudit) { model.revealAudit() }
                    }
                    Label(AppStrings.permissionNote, systemImage: "lock.shield")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(24)
        }
    }

    private var hero: some View {
        HStack(spacing: 28) {
            StorageRing(
                freeBytes: model.freeBytes,
                totalBytes: model.totalBytes
            )

            VStack(alignment: .leading, spacing: 10) {
                Text(AppStrings.appName)
                    .font(.largeTitle.bold())
                Text(AppStrings.subtitle)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(model.scanTimestampText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(AppStrings.scanEstimateNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !model.isDiscoveryCurrent {
                    Label(AppStrings.freshScanRequired, systemImage: "arrow.clockwise")
                        .font(.caption)
                }

                HStack(spacing: 10) {
                    Button(AppStrings.selectSafe) {
                        model.selectRecommended()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.recommendedBytes == 0 || model.isWorking || !model.isDiscoveryCurrent)
                    .help(AppStrings.safeSelectionHelp)

                    if !model.selectedCandidates.isEmpty {
                        Button(AppStrings.reviewCleanup, action: reviewCleanup)
                            .controlSize(.large)
                            .disabled(model.isWorking || !model.isDiscoveryCurrent)
                    }
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .background(.regularMaterial, in: .rect(cornerRadius: 18))
    }

    private var metrics: some View {
        HStack(spacing: 14) {
            MetricCard(
                title: AppStrings.safeToClean,
                value: StorageFormat.bytes(model.recommendedBytes),
                systemImage: "checkmark.shield",
                color: .green
            )
            MetricCard(
                title: AppStrings.needsReview,
                value: StorageFormat.bytes(model.reviewBytes),
                systemImage: "exclamationmark.triangle",
                color: .orange
            )
            MetricCard(
                title: AppStrings.protectedSpace,
                value: StorageFormat.bytes(model.protectedBytes),
                systemImage: "lock.shield",
                color: .blue
            )
            MetricCard(
                title: AppStrings.selected,
                value: StorageFormat.bytes(model.selectedBytes),
                systemImage: "checkmark.circle",
                color: .accentColor
            )
        }
    }
}

private struct StorageRing: View {
    let freeBytes: UInt64?
    let totalBytes: UInt64?

    private var usedFraction: Double {
        guard let totalBytes, let freeBytes, totalBytes > 0 else { return 0 }
        return min(1, max(0, 1 - Double(freeBytes) / Double(totalBytes)))
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(.quaternary, lineWidth: 15)
            Circle()
                .trim(from: 0, to: usedFraction)
                .stroke(
                    AngularGradient(
                        colors: [.cyan, .blue, .indigo],
                        center: .center,
                        startAngle: .degrees(-90),
                        endAngle: .degrees(270)
                    ),
                    style: StrokeStyle(lineWidth: 15, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            VStack(spacing: 3) {
                Text(freeBytes.map(StorageFormat.bytes) ?? AppStrings.menuStorageUnavailable)
                    .font(.title2.monospacedDigit().bold())
                Text(AppStrings.freeSpace)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 148, height: 148)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppStrings.storage)
        .accessibilityValue(freeBytes.map { AppStrings.menuFreeSpace(StorageFormat.bytes($0)) } ?? AppStrings.menuStorageUnavailable)
    }
}

private struct MetricCard: View {
    let title: String
    let value: String
    let systemImage: String
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(value)
                    .font(.headline.monospacedDigit())
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(.quaternary.opacity(0.7), in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

private struct CategoryCard: View {
    let destination: CleanupDestination
    let count: Int
    let bytes: UInt64
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: destination.systemImage)
                        .font(.title2)
                        .foregroundStyle(.tint)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .foregroundStyle(.tertiary)
                }
                Text(destination.title)
                    .font(.headline)
                HStack {
                    Text(AppStrings.resultsCount(count))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(StorageFormat.bytes(bytes))
                        .font(.subheadline.monospacedDigit().bold())
                }
                .font(.subheadline)
            }
            .padding(16)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(.quaternary.opacity(0.65), in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.secondary.opacity(0.18))
        }
        .accessibilityElement(children: .combine)
    }
}
