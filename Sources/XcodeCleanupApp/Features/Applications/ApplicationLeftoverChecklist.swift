//  ApplicationLeftoverChecklist.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 26/11/2026.

import SwiftUI
import XcodeCleanupCore

struct ApplicationLeftoverChecklist: View {
    let items: [ApplicationLeftover]
    let incomplete: Bool
    @Binding var selected: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AppStrings.appRelatedFiles).font(.headline)
            Text(AppStrings.appFilesScope).font(.callout).foregroundStyle(.secondary)
            if incomplete {
                Label(AppStrings.appIncompleteFiles, systemImage: "exclamationmark.triangle").font(.callout)
            } else if items.isEmpty {
                Text(AppStrings.appNoFiles).font(.callout)
            }
            ForEach(items) { item in
                ApplicationLeftoverRow(item: item, isSelected: Binding(
                    get: { selected.contains(item.id) },
                    set: { checked in
                        if checked { selected.insert(item.id) } else { selected.remove(item.id) }
                    }))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ApplicationLeftoverRow: View {
    let item: ApplicationLeftover
    @Binding var isSelected: Bool

    private var text: (title: String, hint: String) {
        switch item.kind {
        case .cache: (AppStrings.appCacheLabel, AppStrings.appCacheHint)
        case .preferences: (AppStrings.appPreferencesLabel, AppStrings.appPreferencesHint)
        case .support: (AppStrings.appSupportLabel, AppStrings.appSupportHint)
        }
    }

    var body: some View {
        let size = StorageFormat.preciseBytes(item.bytes)
        Toggle(isOn: $isSelected) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(text.title).font(.body.bold())
                    Spacer()
                    Text(size).monospacedDigit()
                }
                Text(item.path).font(.caption.monospaced()).fixedSize(horizontal: false, vertical: true)
                Text(text.hint).font(.caption).foregroundStyle(.secondary)
            }.contentShape(Rectangle())
        }
        .toggleStyle(.checkbox)
        .accessibilityLabel(AppStrings.appItemAccessibility(text.title, size: size, path: item.path))
        .accessibilityHint(text.hint)
        .padding(.vertical, 3)
    }
}
