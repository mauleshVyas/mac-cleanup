//
//  CoreStrings.swift
//  XcodeCleanup
//
//  Created by Maulesh Vyas on 17/11/26.
//

import Foundation

enum CoreStrings {
    static let invalidProjectPolicies = "Saved project rules are invalid. Reset the affected rules in Project Budgets before scanning. Other preferences are preserved."
    enum ApplicationUninstall {
        static let moveNotConfirmed = "The app’s move to Trash could not be confirmed. No leftover moves were attempted."
        static let ineligible = "Only a directly installed, independently removable app from the current scan can be moved to Trash."
        static let changed = "This app no longer matches the scan or review. Scan again before moving it to Trash."
        static let protected = "Mac Cleanup cannot uninstall Apple apps, itself, or apps that need their vendor’s uninstaller."
        static let running = "This app or one of its helpers is running. Quit it before reviewing the uninstall again."
        static let verificationFailed = "Mac Cleanup could not verify this app’s size, signature, or running processes. Nothing was moved."
    }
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
