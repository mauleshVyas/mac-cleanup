//  CandidateBrowser.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import SwiftUI
import XcodeCleanupCore

struct CandidateBrowser: View {
    let model: CleanupModel

    var body: some View {
        @Bindable var model = model

        GeometryReader { geometry in
            VStack(spacing: 0) {
                browserHeader
                Divider()
                controls(filter: $model.filter, sort: $model.sort)
                Divider()

                if model.filteredCandidates.isEmpty {
                    ContentUnavailableView(
                        emptyTitle,
                        systemImage: model.destination.systemImage,
                        description: Text(emptyMessage)
                    )
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            ForEach(groupedCandidates, id: \.category) { group in
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text(group.category)
                                            .font(.headline)
                                        Text(AppStrings.resultsCount(group.items.count))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text(StorageFormat.bytes(group.items.reduce(0) { $0 + $1.bytes }))
                                            .font(.subheadline.monospacedDigit().bold())
                                    }
                                    ForEach(group.items) { candidate in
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
                        }
                        .padding(20)
                    }
                    .defaultScrollAnchor(.top)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
        }
    }

    private var emptyTitle: String {
        guard model.destinationCandidates.isEmpty else { return AppStrings.noMatchesTitle }
        return model.destination == .smartCleanup ? AppStrings.noQuickCandidates : AppStrings.noFindingsTitle
    }

    private var emptyMessage: String {
        guard model.destinationCandidates.isEmpty else { return AppStrings.noMatchesMessage }
        return model.destination == .smartCleanup ? AppStrings.noQuickCandidatesDetail : AppStrings.noFindingsMessage
    }

    private var browserHeader: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: model.destination.systemImage)
                .font(.title)
                .foregroundStyle(.tint)
                .frame(width: 38, height: 38)
                .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 5) {
                Text(headerTitle)
                    .font(.title2.bold())
                Text(headerMessage)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            VStack(alignment: .trailing, spacing: 3) {
                Text(StorageFormat.bytes(model.filteredCandidates.reduce(0) { $0 + $1.bytes }))
                    .font(.title2.monospacedDigit().bold())
                Text(AppStrings.resultsCount(model.filteredCandidates.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
    }

    private func controls(
        filter: Binding<CleanupFilter>,
        sort: Binding<CandidateSort>
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                riskFilter(filter)
                sortPicker(sort)
                Spacer(minLength: 0)
                selectionButtons
            }
            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 10) {
                    riskFilter(filter)
                    Spacer(minLength: 0)
                    sortPicker(sort)
                }
                selectionButtons
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func riskFilter(_ selection: Binding<CleanupFilter>) -> some View {
        if supportsRiskFilter {
            Picker(AppStrings.filterBy, selection: selection) {
                ForEach(CleanupFilter.allCases) { filter in
                    Text(filter.rawValue).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func sortPicker(_ selection: Binding<CandidateSort>) -> some View {
        Picker(AppStrings.sortBy, selection: selection) {
            ForEach(CandidateSort.allCases) { sort in
                Text(sort.rawValue).tag(sort)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .help(AppStrings.sortWithinCategories)
    }

    private var selectionButtons: some View {
        HStack(spacing: 10) {
            Button(AppStrings.selectRecommended) {
                model.selectRecommendedVisible()
            }
            .help(AppStrings.selectVisibleSafeHelp)
            .disabled(model.recommendedFilteredIDs.isSubset(of: model.selectedIDs) || model.isWorking || !model.isDiscoveryCurrent)

            Button(AppStrings.selectAll) {
                model.selectAllVisible()
            }
            .help(AppStrings.selectAllHelp)
            .disabled(!model.hasUnselectedFilteredCandidates || model.isWorking || !model.isDiscoveryCurrent)

            Button(AppStrings.clearSelection) {
                model.clearSelection()
            }
            .disabled(model.selectedIDs.isEmpty || model.isWorking)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var groupedCandidates: [(category: String, items: [CleanupCandidate])] {
        let groups = Dictionary(grouping: model.filteredCandidates, by: \.category)
        return groups.map { (category: $0.key, items: $0.value) }
            .sorted { lhs, rhs in
                let lhsBytes = lhs.items.reduce(0) { $0 + $1.bytes }
                let rhsBytes = rhs.items.reduce(0) { $0 + $1.bytes }
                return lhsBytes == rhsBytes
                    ? lhs.category.localizedStandardCompare(rhs.category) == .orderedAscending
                    : lhsBytes > rhsBytes
            }
    }

    private var supportsRiskFilter: Bool {
        switch model.destination {
        case .developer, .caches, .logs:
            true
        default:
            false
        }
    }

    private var headerTitle: String {
        switch model.destination {
        case .smartCleanup: AppStrings.smartCleanTitle
        case .protected: AppStrings.protectedTitle
        case .largeFiles: AppStrings.largeFilesTitle
        case .systemData: AppStrings.systemDataTitle
        default: model.destination.title
        }
    }

    private var headerMessage: String {
        switch model.destination {
        case .smartCleanup: AppStrings.smartCleanMessage
        case .protected: AppStrings.protectedMessage
        case .largeFiles: AppStrings.largeFilesMessage
        case .systemData: AppStrings.systemDataMessage
        default: AppStrings.apfsNote
        }
    }
}
