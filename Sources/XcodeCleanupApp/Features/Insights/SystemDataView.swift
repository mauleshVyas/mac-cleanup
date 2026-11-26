//  Created by Maulesh Vyas on 26/11/2026.
import SwiftUI
import XcodeCleanupCore

/// A read-only inventory. None of the measured rows can enter a cleanup selection.
struct SystemDataView: View {
    let breakdown: SystemDataBreakdown
    let warnings: [String]
    let query: String
    let reveal: (StorageMeasurement) -> Void
    let openSettings: () -> Void

    private func matches(_ value: String) -> Bool {
        query.isEmpty || value.localizedCaseInsensitiveContains(query)
    }

    var body: some View {
        let rows = breakdown.ranked.filter { matches($0.label) || matches($0.category) || matches($0.path) }
        let unknown = breakdown.unmeasured.filter(matches)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                Text(AppStrings.systemDataTitle).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(AppStrings.systemScope)
                Text(AppStrings.readOnlySystemData).foregroundStyle(.secondary)
                Text(AppStrings.measuredLocations).font(.headline).accessibilityAddTraits(.isHeader)
                if rows.isEmpty {
                    Text(query.isEmpty ? AppStrings.noKnownSizes : AppStrings.noMatchesTitle)
                }
                ForEach(rows) { row in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(row.label).font(.headline)
                            Text(row.category).foregroundStyle(.secondary)
                            Text(row.path).font(.caption).textSelection(.enabled)
                        }
                        Spacer()
                        Text(StorageFormat.preciseBytes(row.bytes)).monospacedDigit()
                        Button { reveal(row) } label: { Image(systemName: "folder") }
                            .accessibilityLabel(AppStrings.revealLocation(row.label))
                            .help(AppStrings.revealInFinder)
                    }
                    Divider()
                }
                if !unknown.isEmpty {
                    Text(AppStrings.unmeasuredLocations).font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(unknown, id: \.self) { Text($0).textSelection(.enabled) }
                }
                if !warnings.isEmpty {
                    Text(AppStrings.coverageNotes).font(.headline).accessibilityAddTraits(.isHeader)
                    Text(warnings.joined(separator: "\n"))
                }
                Text(AppStrings.outsideScan).font(.headline).accessibilityAddTraits(.isHeader)
                Text(AppStrings.systemLimits)
                Button(AppStrings.openStorageSettings, action: openSettings)
            }.padding(20)
        }
    }
}
