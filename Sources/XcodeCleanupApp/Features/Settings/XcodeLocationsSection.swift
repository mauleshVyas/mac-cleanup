//
//  XcodeLocationsSection.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 30/11/2026.
//

import SwiftUI
import UniformTypeIdentifiers

/// Additional scan roots, not permissions to remove the selected folders.
struct XcodeLocationsSection: View {
    @Binding var derived: String?
    @Binding var archives: String?
    @State private var choosingDerived = false
    @State private var showingPicker = false
    @State private var pickerError: String?

    var body: some View {
        Section(AppStrings.xcodeLocations) {
            row(AppStrings.derivedLocation, selection: $derived, isDerived: true)
            row(AppStrings.archiveLocation, selection: $archives, isDerived: false)
            Text(AppStrings.xcodeLocationHint).font(.caption).foregroundStyle(.secondary)
            if let pickerError {
                Text(pickerError).foregroundStyle(.secondary)
            }
        }
        .fileImporter(isPresented: $showingPicker, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                if choosingDerived { derived = url.path } else { archives = url.path }
                pickerError = nil
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { pickerError = error.localizedDescription }
            }
        }
    }

    private func row(_ title: String, selection: Binding<String?>, isDerived: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Button(AppStrings.chooseLocation) {
                    choosingDerived = isDerived
                    showingPicker = true
                }
                .accessibilityLabel(AppStrings.chooseXcodeLocation(title))
                if selection.wrappedValue != nil {
                    Button(AppStrings.clearLocation) { selection.wrappedValue = nil }
                        .accessibilityLabel(AppStrings.clearXcodeLocation(title))
                }
            }
            if let path = selection.wrappedValue {
                Text(verbatim: path).font(.caption).textSelection(.enabled)
            }
        }
        .buttonStyle(.borderless)
        .accessibilityElement(children: .contain)
    }
}
