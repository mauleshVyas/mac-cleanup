//
//  CoreStrings.swift
//  XcodeCleanup
//
//  Created by Maulesh Vyas on 17/11/26.
//

import Foundation

enum CoreStrings {
    static let invalidProjectPolicies = "Saved project rules are invalid. Reset the affected rules in Project Budgets before scanning. Other preferences are preserved."
    enum Restore {
        static let invalidBatch = "These receipts do not identify distinct items and original locations from one cleanup session. Review the individual receipts."
        static let unknownOriginalLocation = "This older Trash receipt has no verified original location. Restore the item manually in Finder."
        static let unavailableUsageCheck = "The app could not verify running processes and open files. Nothing was restored. Try again after closing development tools."
        static let developmentToolsRunning = "Quit Xcode, Simulator, and active build or test tools before restoring this item."

        static func unsafeDestination(_ path: String) -> String {
            "Restore is limited to an existing, unredirected folder inside your home folder and outside Trash: \(path)"
        }

        static func changedItem(_ path: String) -> String {
            "The staged item changed or is missing and could not be restored: \(path)"
        }

        static func unsafeTrash(_ path: String) -> String {
            "This item could not be restored because the Trash location is missing or redirected: \(path)"
        }

        static func destinationExists(_ path: String) -> String {
            "An item already exists at the original location. Restore never replaces or merges existing items: \(path)"
        }

        static func itemInUse(_ path: String) -> String {
            "A running process is using this location. Close it before restoring: \(path)"
        }

        static func moveFailed(_ path: String, reason: String) -> String {
            "The item could not be restored to \(path). \(reason)"
        }
    }
}
