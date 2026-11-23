import SwiftUI
import XcodeCleanupCore

struct ContentView: View {
    let model: CleanupModel

    var body: some View {
        @Bindable var model = model

        NavigationSplitView {
            Sidebar(model: model, destination: $model.destination)
                .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 260)
        } detail: {
            searchableDetail(searchText: $model.searchText)
                .safeAreaInset(edge: .top, spacing: 0) { ScanControlView(model: model) }
                .navigationTitle(model.destination.title)
                .toolbar { toolbar }
        }
        .frame(minWidth: 1_040, minHeight: 720)
        .sheet(item: $model.presentedReview) { review in
            CleanupReviewSheet(review: review, model: model)
        }
        .sheet(item: $model.presentedStagedReview) { review in
            StagedDeletionReviewSheet(model: model, review: review)
        }
        .sheet(item: $model.restoringItem) { item in
            RestoreReviewSheet(model: model, item: item)
        }
        .sheet(item: $model.presentedCleanupReport) { report in
            CleanupRunReportView(report: report, model: model)
        }
        .alert(AppStrings.cleanupError, isPresented: $model.isShowingError) {
            Button(AppStrings.okay) {
                model.errorMessage = nil
            }
        } message: {
            Text(model.errorMessage ?? AppStrings.unknownError)
        }
        .task {
            if model.auditSession == nil {
                model.scan()
            }
        }
        .onChange(of: model.destination) {
            model.searchText = ""
            model.filter = .all
        }
    }

    @ViewBuilder
    private func searchableDetail(searchText: Binding<String>) -> some View {
        if model.auditSession != nil && model.destination != .overview && model.destination != .staged && model.destination != .growth && model.destination != .guidance {
            detail.searchable(text: searchText, placement: .toolbar, prompt: AppStrings.searchCandidates)
        } else {
            detail
        }
    }

    @ViewBuilder
    private var detail: some View {
        if model.auditSession == nil && model.isWorking {
            Spacer()
        } else if model.auditSession == nil {
            EmptyScanView(scan: model.scan)
        } else {
            switch model.destination {
            case .overview:
                OverviewView(model: model, reviewCleanup: model.presentSelectedReview)
            case .growth:
                StorageInsightsView(model: model)
            case .guidance:
                ScanGuidanceView(model: model)
            case .staged:
                StagedItemsView(model: model)
            default:
                CandidateBrowser(model: model)
                    .id(model.destination)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if !model.selectedCandidates.isEmpty {
                Button(action: model.presentSelectedReview) {
                    Label(AppStrings.reviewCleanup, systemImage: "checklist")
                }
                .buttonStyle(.borderedProminent)
                .help(AppStrings.reviewSelectionHelp(model.selectedCandidates.count))
                .disabled(model.isWorking || !model.isDiscoveryCurrent)
            }

            Button {
                model.scan()
            } label: {
                Label(
                    model.auditSession == nil ? AppStrings.scanNow : AppStrings.rescan,
                    systemImage: "arrow.clockwise"
                )
            }
            .disabled(model.isWorking)
        }
    }

}

private struct CleanupReviewSheet: View {
    let review: CleanupReview
    let model: CleanupModel

    @Environment(\.dismiss) private var dismiss
    @State private var showSimulatorConfirmation = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(review.isRecommendedOnly ? AppStrings.quickCleanupTitle : AppStrings.reviewCleanup)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(AppStrings.reviewSummary(
                    itemCount: review.candidates.count,
                    size: StorageFormat.bytes(review.bytes)
                ))
                .font(.headline)
                Text(review.isRecommendedOnly ? AppStrings.quickReviewMessage : AppStrings.reviewOnlyMessage)
                    .foregroundStyle(.secondary)
                if !review.trashCandidates.isEmpty {
                    Text(AppStrings.cleanupBusyReview).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(20)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    reviewSection(
                        AppStrings.reviewTrashSection,
                        message: AppStrings.reviewTrashMessage,
                        candidates: review.trashCandidates
                    )
                    reviewSection(
                        AppStrings.reviewSimulatorSection,
                        message: AppStrings.reviewSimulatorMessage,
                        candidates: review.irreversibleCandidates
                    )
                }
                .padding(20)
            }
            .frame(height: 320)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                if !model.isCurrent(review) {
                    Label(AppStrings.reviewChangedMessage, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button(review.isRecommendedOnly ? AppStrings.cancel : AppStrings.backToSelection, role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    if review.irreversibleCandidates.isEmpty {
                        Button(review.isRecommendedOnly ? AppStrings.moveSafeToTrash : AppStrings.moveToTrash, role: .destructive) {
                            apply(allowIrreversible: false)
                        }
                        .disabled(!model.isCurrent(review))
                    } else {
                        Button(AppStrings.confirmSimulatorDeletion) {
                            showSimulatorConfirmation = true
                        }
                        .disabled(!model.isCurrent(review))
                    }
                }
            }
            .padding(20)
        }
        .frame(width: 640)
        .alert(AppStrings.simulatorDeleteTitle, isPresented: $showSimulatorConfirmation) {
            Button(AppStrings.cancel, role: .cancel) {}
                .keyboardShortcut(.defaultAction)
            Button(
                review.trashCandidates.isEmpty
                    ? AppStrings.reviewSimulatorSection
                    : AppStrings.moveAndDeleteSimulatorData,
                role: .destructive
            ) {
                apply(allowIrreversible: true)
            }
        } message: {
            Text(AppStrings.simulatorConfirmation(
                simulatorCount: review.irreversibleCandidates.count,
                trashCount: review.trashCandidates.count
            ))
        }
    }

    @ViewBuilder
    private func reviewSection(
        _ title: String,
        message: String,
        candidates: [CleanupCandidate]
    ) -> some View {
        if !candidates.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .foregroundStyle(.secondary)
                ForEach(candidates) { candidate in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(candidate.label).font(.headline)
                            RiskBadge(risk: candidate.risk)
                            Spacer(minLength: 8)
                            Text(StorageFormat.bytes(candidate.bytes))
                                .monospacedDigit()
                        }
                        Text(candidate.reason)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let path = candidate.path {
                            DetailLine(title: AppStrings.path, value: path)
                        }
                        if let identifier = candidate.identifier {
                            DetailLine(title: AppStrings.simulatorID, value: identifier)
                        }
                        if let deviceSet = candidate.deviceSet {
                            DetailLine(title: AppStrings.simulatorDeviceSet, value: deviceSet)
                        }
                        DetailLine(title: AppStrings.regenerationCost, value: candidate.regenerationCost)
                    }
                    .padding(12)
                    .background(.quaternary.opacity(0.55), in: .rect(cornerRadius: 10))
                    .accessibilityElement(children: .contain)
                }
            }
        }
    }

    private func apply(allowIrreversible: Bool) {
        if model.applyReviewedSelection(review, allowIrreversible: allowIrreversible) {
            dismiss()
        }
    }
}

private struct Sidebar: View {
    let model: CleanupModel
    @Binding var destination: CleanupDestination

    var body: some View {
        List(selection: $destination) {
            SidebarRow(destination: .overview, count: nil)
            SidebarRow(destination: .growth, count: nil)

            Section(AppStrings.cleanupSection) {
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
                    count: model.candidates(for: .systemData).count
                )
            }

            Section(AppStrings.safetySection) {
                SidebarRow(destination: .guidance, count: model.scanIssues.count)
                SidebarRow(
                    destination: .protected,
                    count: model.candidates(for: .protected).count
                )
                SidebarRow(destination: .staged, count: model.stagedItems.count)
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

private struct ScanProgressView: View {
    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .stroke(.quaternary, lineWidth: 12)
                    .frame(width: 112, height: 112)
                ProgressView()
                    .controlSize(.large)
            }
            VStack(spacing: 7) {
                Text(AppStrings.scanning)
                    .font(.title2.bold())
                Text(AppStrings.scanningDetail)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

private struct EmptyScanView: View {
    let scan: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(AppStrings.noAuditTitle, systemImage: "internaldrive")
        } description: {
            Text(AppStrings.noAuditMessage)
        } actions: {
            Button(AppStrings.scanNow, action: scan)
                .buttonStyle(.borderedProminent)
        }
    }
}

private struct OverviewView: View {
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

private struct CandidateBrowser: View {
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

private struct CandidateRow: View {
    let candidate: CleanupCandidate
    let isSelected: Bool
    let isWorking: Bool
    let toggle: () -> Void
    let reveal: () -> Void
    let exclude: () -> Void
    let guidance: () -> Void

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Button(action: toggle) {
                    Image(systemName: selectionSymbol)
                        .font(.title3)
                        .foregroundStyle(selectionColor)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .disabled(!candidate.isActionable || isWorking)
                .accessibilityLabel(AppStrings.candidateAccessibilityLabel(
                    label: candidate.label,
                    size: StorageFormat.bytes(candidate.bytes),
                    risk: candidate.risk.displayName
                ))
                .accessibilityHint(
                    candidate.isActionable
                        ? AppStrings.selectCandidateHint
                        : AppStrings.protectedCandidateHint
                )

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(candidate.label)
                            .font(.headline)
                            .lineLimit(1)
                        RiskBadge(risk: candidate.risk)
                    }
                    Text(candidate.reason)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(isExpanded ? nil : 2)
                }

                Spacer(minLength: 16)

                Text(StorageFormat.bytes(candidate.bytes))
                    .font(.title3.monospacedDigit().bold())
                    .foregroundStyle(candidate.isActionable ? .primary : .secondary)
                    .frame(minWidth: 90, alignment: .trailing)

                Button {
                    isExpanded.toggle()
                } label: {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppStrings.detailsFor(candidate.label))
                .accessibilityValue(isExpanded ? AppStrings.detailsExpanded : AppStrings.detailsCollapsed)
            }
            .padding(14)

            if isExpanded {
                Divider()
                    .padding(.leading, 50)
                VStack(alignment: .leading, spacing: 10) {
                    if let path = candidate.path {
                        DetailLine(title: AppStrings.path, value: path)
                    }
                    if let identifier = candidate.identifier {
                        DetailLine(title: AppStrings.simulatorID, value: identifier)
                    }
                    DetailLine(
                        title: AppStrings.regenerationCost,
                        value: candidate.regenerationCost
                    )
                    if !candidate.evidence.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(AppStrings.evidence)
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                            ForEach(candidate.evidence, id: \.self) { evidence in
                                Label(evidence, systemImage: "checkmark.circle")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if candidate.path != nil {
                        Button(AppStrings.revealInFinder, action: reveal)
                            .controlSize(.small)
                    }
                    if !candidate.isActionable {
                        Button(AppStrings.scanGuidance, action: guidance).controlSize(.small)
                    }
                }
                .padding(.horizontal, 50)
                .padding(.bottom, 14)
            }
        }
        .background(isSelected ? Color.accentColor.opacity(0.11) : Color.secondary.opacity(0.055))
        .clipShape(.rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(isSelected ? Color.accentColor.opacity(0.55) : Color.clear)
        }
        .contextMenu {
            if candidate.path != nil {
                Button(AppStrings.revealInFinder, action: reveal)
                Button(AppStrings.neverSuggest, action: exclude)
                    .disabled(isWorking)
            }
        }
    }

    private var selectionSymbol: String {
        guard candidate.isActionable else { return "lock.fill" }
        return isSelected ? "checkmark.circle.fill" : "circle"
    }

    private var selectionColor: Color {
        guard candidate.isActionable else { return .secondary }
        return isSelected ? .accentColor : .secondary
    }
}

private struct DetailLine: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption)
                .textSelection(.enabled)
        }
    }
}

private struct RiskBadge: View {
    let risk: CandidateRisk

    var body: some View {
        Text(risk.displayName)
            .font(.caption2.bold())
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.13), in: .capsule)
    }

    private var color: Color {
        switch risk {
        case .regenerable: .green
        case .destructive: .orange
        case .preserve: .blue
        }
    }
}
