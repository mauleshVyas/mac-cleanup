//  CleanupDestination.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 23/11/2026.

import Foundation
import XcodeCleanupCore

enum CleanupDestination: String, CaseIterable, Identifiable {
    case overview
    case growth
    case guidance
    case smartCleanup
    case developer
    case projectBundles
    case caches
    case logs
    case largeFiles
    case applications
    case systemData
    case protected
    case staged
    case journal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: AppStrings.overview
        case .growth: AppStrings.whatGrew
        case .guidance: AppStrings.scanGuidance
        case .smartCleanup: AppStrings.smartCleanup
        case .developer: AppStrings.developer
        case .projectBundles: AppStrings.budgetReviewTitle
        case .caches: AppStrings.caches
        case .logs: AppStrings.logs
        case .largeFiles: AppStrings.largeFiles
        case .applications: AppStrings.applications
        case .systemData: AppStrings.systemData
        case .protected: AppStrings.protected
        case .staged: AppStrings.staged
        case .journal: AppStrings.sessionHistory
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "gauge.with.dots.needle.50percent"
        case .growth: "chart.bar.xaxis"
        case .guidance: "questionmark.circle"
        case .smartCleanup: "sparkles"
        case .developer: "hammer"
        case .projectBundles: "shippingbox"
        case .caches: "tray.full"
        case .logs: "doc.text.magnifyingglass"
        case .largeFiles: "doc.badge.ellipsis"
        case .applications: "square.grid.2x2"
        case .systemData: "internaldrive"
        case .protected: "lock.shield"
        case .staged: "trash"
        case .journal: "clock.arrow.circlepath"
        }
    }

    var area: CleanupArea? {
        switch self {
        case .developer: .developer
        case .caches: .caches
        case .logs: .logs
        case .largeFiles: .largeFiles
        case .applications: .applications
        case .systemData: .systemData
        default: nil
        }
    }
}
