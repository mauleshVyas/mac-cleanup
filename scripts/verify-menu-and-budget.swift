//  Mac Cleanup — fixture-only native accessibility smoke test.
//  Created by Maulesh Vyas on 25/11/2026.
//  Requires an already running isolated DEBUG fixture, never the installed app.
import AppKit
import ApplicationServices

struct CheckFailure: Error, CustomStringConvertible { let description: String; init(_ s: String) { description = s } }
func expect(_ value: Bool, _ message: String) throws { if !value { throw CheckFailure(message) } }
func attr(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, key as CFString, &value) == .success ? value : nil
}
func string(_ e: AXUIElement, _ key: String) -> String { attr(e, key) as? String ?? "" }
func label(_ e: AXUIElement) -> String {
    [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].map { string(e, $0 as String) }.joined(separator: " ")
}
func flatten(_ roots: [AXUIElement]) -> [AXUIElement] {
    // AX is a graph. In particular the Window menu can lead back to itself.
    // These checks inspect window content, never menus or menu-bar descendants.
    var seen = Set<AXUIElement>(), result: [AXUIElement] = []
    func visit(_ e: AXUIElement, depth: Int) {
        guard depth < 24, seen.count < 1800, seen.insert(e).inserted else { return }
        let role = string(e, kAXRoleAttribute)
        guard !["AXMenuBar", "AXMenuBarItem", "AXMenu", "AXMenuItem"].contains(role) else { return }
        result.append(e)
        for child in attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { visit(child, depth: depth + 1) }
    }
    for root in roots { visit(root, depth: 0) }
    return result
}
func until(_ test: () -> AXUIElement?, _ message: String) throws -> AXUIElement {
    let end = Date().addingTimeInterval(5)
    repeat {
        if let item = test() { return item }
        Thread.sleep(forTimeInterval: 0.1)
    } while Date() < end
    throw CheckFailure(message)
}
func press(_ e: AXUIElement) throws {
    try expect(AXUIElementPerformAction(e, kAXPressAction as CFString) == .success, "Cannot press " + label(e))
}

/// Search only direct menu items on the identified fixture; never follow menu backlinks.
func applicationCommand(_ name: String, of app: AXUIElement) throws -> AXUIElement {
    func children(_ element: AXUIElement) -> [AXUIElement] {
        attr(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    return try until({
        guard let bar = attr(app, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        for top in children(bar as! AXUIElement) {
            for menu in children(top) where string(menu, kAXRoleAttribute) == "AXMenu" {
                if let item = children(menu).first(where: { string($0, kAXRoleAttribute) == "AXMenuItem"
                    && string($0, kAXTitleAttribute) == name
                    && (attr($0, kAXEnabledAttribute) as? NSNumber)?.boolValue == true }) { return item }
            }
        }
        return nil
    }, "No enabled fixture menu command: " + name)
}

func fixtureRoot() throws -> AXUIElement {
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.codex.mac-cleanup.budget-fixture")
    guard apps.count == 1, let app = apps.first,
          app.bundleURL?.lastPathComponent == "Mac Cleanup Fixture.app" else { throw CheckFailure("Isolated fixture required") }
    return AXUIElementCreateApplication(app.processIdentifier)
}

/// Real delivery smoke test. Start this before launching the authorized banner fixture.
/// Never act on another app's notification, a permission prompt, or a generic button.
func openFixtureBanner(namedAction: Bool, watch: Bool, critical: Bool) throws {
    guard let center = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first
    else { throw CheckFailure("Notification Center is unavailable") }
    let ax = AXUIElementCreateApplication(center.processIdentifier)
    let deadline = Date().addingTimeInterval(30)
    repeat {
        let windows = attr(ax, kAXWindowsAttribute) as? [AXUIElement] ?? []
        let body = critical ? "Safe to rebuild: Example completed build cache"
                         : watch ? "Mac Cleanup Fixture: the synthetic watched item can be reviewed. No real files are used."
                         : "Demo:QA exceeded its test budget. Open to review the fixture bundles. No real files are used."
        for e in flatten(windows) where string(e, kAXRoleAttribute) == "AXGroup" && label(e).contains(body) {
            var raw: CFArray?
            AXUIElementCopyActionNames(e, &raw)
            let names = raw as? [String] ?? []
            let title = critical ? "Review Safe Items…" : watch ? "Review Item" : "Review Test Bundles…"
            guard let review = names.first(where: { $0 == title || $0.hasPrefix("Name:" + title + "\n") }),
                  names.contains(kAXPressAction) else { continue }
            if CommandLine.arguments.contains("--closed-window") {
                let app = try fixtureRoot()
                func mainWindow() -> AXUIElement? {
                    (attr(app, kAXWindowsAttribute) as? [AXUIElement])?.first { string($0, kAXSubroleAttribute) == kAXStandardWindowSubrole }
                }
                guard let window = mainWindow(), let close = attr(window, kAXCloseButtonAttribute),
                      CFGetTypeID(close) == AXUIElementGetTypeID() else { throw CheckFailure("Fixture window not available to close") }
                try press(close as! AXUIElement)
                _ = try until({ mainWindow() == nil ? app : nil }, "Fixture main window did not close")
                print("Verified fixture main window closed before action")
            }
            let action = namedAction ? review : kAXPressAction
            try expect(AXUIElementPerformAction(e, action as CFString) == .success, "System did not accept the fixture action")
            print(namedAction ? "Opened named " + title + " action" : "Opened fixture banner")
            return
        }
        Thread.sleep(forTimeInterval: 0.15)
    } while Date() < deadline
    throw CheckFailure("Exact actionable fixture banner not found")
}

func run() throws {
    try expect(AXIsProcessTrusted(), "Accessibility access is unavailable")
    if CommandLine.arguments.contains("--banner") || CommandLine.arguments.contains("--banner-action") {
        try openFixtureBanner(namedAction: CommandLine.arguments.contains("--banner-action"),
                              watch: CommandLine.arguments.contains("--ready-watch-banner"),
                              critical: CommandLine.arguments.contains("--critical-space"))
    }
    let root = try fixtureRoot()
    func windows() -> [AXUIElement] { flatten(attr(root, kAXWindowsAttribute) as? [AXUIElement] ?? []) }
    func find(_ role: String, _ name: String) -> AXUIElement? {
        windows().first { string($0, kAXRoleAttribute) == role && (name.isEmpty || label($0).localizedCaseInsensitiveContains(name)) }
    }
    func get(_ role: String, _ name: String) throws -> AXUIElement {
        try until({ find(role, name) }, "Missing " + role + ": " + name)
    }
    func extras() throws -> AXUIElement {
        guard let value = attr(root, kAXExtrasMenuBarAttribute), CFGetTypeID(value) == AXUIElementGetTypeID(),
              let item = (attr(value as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement])?.first else {
            throw CheckFailure("Fixture menu-bar icon unavailable")
        }
        return item
    }
    if CommandLine.arguments.contains("--dump") {
        for e in windows() { print(string(e, kAXRoleAttribute), label(e)) }
        return
    }
    func sheet() -> [AXUIElement] { find("AXSheet", "").map { flatten([$0]) } ?? [] }
    func button(_ name: String) -> AXUIElement? {
        sheet().first { string($0, kAXRoleAttribute) == "AXButton" && label($0).trimmingCharacters(in: .whitespacesAndNewlines) == name }
    }
    func sheetButton(_ name: String, enabled: Bool = true) throws -> AXUIElement {
        try until({
            guard let control = button(name), (attr(control, kAXEnabledAttribute) as? NSNumber)?.boolValue == enabled else { return nil }
            return control
        }, "Expected \(name) to be \(enabled ? "enabled" : "disabled")")
    }
    func checkbox(_ name: String, checked: Bool) throws -> AXUIElement {
        try until({ sheet().first {
            string($0, kAXRoleAttribute) == "AXCheckBox" && label($0).contains(name)
                && (attr($0, kAXValueAttribute) as? NSNumber)?.boolValue == checked
        } }, "Expected \(name) to be \(checked ? "checked" : "unchecked")")
    }
    func selectedSummary(_ count: Int) throws {
        let summary = "Selected: \(count) \(count == 1 ? "item" : "items") ·"
        _ = try until({ sheet().first { label($0).contains(summary) } }, "Missing review summary: " + summary)
    }
    let trashReceipt = CommandLine.arguments.contains("--receipt-trash")
    let path = "/private/tmp/mac-cleanup-refresh-preview/"
    let first = "Example completed build cache", second = "Example package cache"
    if CommandLine.arguments.contains("--quick-checkboxes") {
        _ = try get("AXCheckBox", first) // Wait for the cleanup-refresh fixture scan to finish.
        try expect(find("AXSheet", "") == nil, "Ordinary Quick Cleanup needs to start without a sheet")
        try press(applicationCommand("Quick Cleanup…", of: root))
        _ = try checkbox(first, checked: true)
        _ = try checkbox(second, checked: true)
        let initial = sheet().map(label).joined(separator: "\n")
        try expect(initial.contains("Quick Cleanup") && initial.contains(path + "cache") && initial.contains(path + "other")
                   && !initial.contains("protected") && sheet().filter({ string($0, kAXRoleAttribute) == "AXCheckBox" }).count == 2,
                   "Refusing to confirm anything but the two synthetic safe rows")
        let move = "Move Safe Items to Trash"
        try selectedSummary(2)
        _ = try sheetButton(move)
        try press(sheetButton("Deselect All"))
        _ = try checkbox(first, checked: false)
        _ = try checkbox(second, checked: false)
        try selectedSummary(0)
        _ = try sheetButton(move, enabled: false)
        try press(sheetButton("Select All"))
        _ = try checkbox(first, checked: true)
        try press(checkbox(second, checked: true))
        _ = try checkbox(second, checked: false)
        try selectedSummary(1)
        try press(sheetButton(move))
        _ = try get("AXStaticText", "Moved to Trash: 1")
        let receipt = sheet().map(label).joined(separator: "\n")
        try expect(receipt.contains(first) && receipt.contains(path + "Trash/cache:cache") && !receipt.contains(second),
                   "Quick Cleanup receipt did not account for only the checked row")
        try press(sheetButton("Done"))
        _ = try until({
            guard find("AXSheet", "") == nil, find("AXCheckBox", first) == nil, let kept = find("AXCheckBox", second),
                  (attr(kept, kAXEnabledAttribute) as? NSNumber)?.boolValue == true else { return nil }
            return kept
        }, "Unchecked fixture did not remain available after Quick Cleanup")
        print("PASS: ordinary Quick Cleanup menu → editable native checkboxes → one checked move; unchecked row remains")
        return
    }
    if CommandLine.arguments.contains("--critical-space-permanent") {
        let trash = "Move Selected to Trash", permanent = "Delete Permanently…"
        let confirm = "Permanently Delete Reviewed Items"
        _ = try checkbox(second, checked: true)
        let initial = sheet().map(label).joined(separator: "\n")
        try expect(initial.contains("Review Safe Items") && initial.contains(path + "cache") && initial.contains(path + "other")
                   && !initial.contains(path + "protected") && initial.contains("Moving to Trash alone doesn’t free space.")
                   && initial.contains("Cancel there to keep them in Trash."),
                   "Refusing to act on anything but the two safe synthetic suggestions and their disclosure")
        try press(checkbox(first, checked: true))
        try press(checkbox(second, checked: true))
        _ = try sheetButton(trash, enabled: false)
        _ = try sheetButton(permanent, enabled: false)
        try press(checkbox(second, checked: false))
        _ = try checkbox(first, checked: false)
        _ = try checkbox(second, checked: true)
        let toTrash = try sheetButton(trash)
        let toPermanent = try sheetButton(permanent)
        if CommandLine.arguments.contains("--cancel-review") {
            try press(sheetButton("Cancel"))
            _ = try until({ find("AXSheet", "") == nil ? root : nil }, "Initial Cancel did not dismiss")
            print("PASS: exact safe suggestions, empty selection disabled, subset cancelled before staging")
            return
        }
        if CommandLine.arguments.contains("--trash-subset") {
            try press(toTrash)
            _ = try get("AXStaticText", "Moved to Trash: 1")
            try expect(button(confirm) == nil, "Trash unexpectedly offered irreversible confirmation")
            try press(sheetButton("Done"))
            _ = try until({ find("AXSheet", "") == nil ? root : nil }, "Trash receipt did not dismiss")
            print("PASS: default Trash action staged only the checked synthetic row")
            return
        }
        let finalSubset = CommandLine.arguments.contains("--final-subset")
        if finalSubset { try press(checkbox(first, checked: false)) }
        try press(finalSubset ? sheetButton(permanent) : toPermanent)
        _ = try sheetButton(confirm)
        let staged = sheet().map(label).joined(separator: "\n")
        try expect(staged.contains(path + "Trash/cache:other") && staged.contains(second)
                   && staged.contains("This cannot be undone.") && staged.contains(first) == finalSubset
                   && staged.contains(path + "Trash/cache:cache") == finalSubset && !staged.contains("protected"),
                   "Unexpected final confirmation: not the exact newly staged synthetic receipt")
        try selectedSummary(finalSubset ? 2 : 1)
        if finalSubset { try press(checkbox(first, checked: true)) }
        try press(checkbox(second, checked: true))
        try selectedSummary(0)
        _ = try sheetButton(confirm, enabled: false)
        try press(checkbox(second, checked: false))
        try selectedSummary(1)
        if finalSubset { _ = try checkbox(first, checked: false) }
        if CommandLine.arguments.contains("--confirm-fixture") {
            try press(sheetButton(confirm))
            _ = try get("AXStaticText", "Permanently deleted: 1")
            let receipt = sheet().map(label).joined(separator: "\n")
            try expect(receipt.contains(second) && receipt.contains(path + "Trash/cache:other") && !receipt.contains(first),
                       "Permanent-deletion receipt included an unchecked row or omitted the checked row")
            try press(sheetButton("Done"))
            _ = try until({ find("AXSheet", "") == nil ? root : nil }, "Simulated deletion receipt did not dismiss")
            print("PASS: selected subset alone reached separate confirmation and simulated permanent-deletion receipt")
        } else {
            try press(sheetButton("Cancel"))
            _ = try until({ find("AXSheet", "") == nil ? root : nil }, "Final Cancel did not dismiss")
            _ = try get("AXWindow", "Overview")
            try expect(find("AXStaticText", "Permanently deleted: 1") == nil, "Cancel produced a deletion receipt")
            print("PASS: cancelled the exact final confirmation in Overview without a permanent-deletion receipt")
        }
        return
    }
    if CommandLine.arguments.contains("--critical-space") {
        let sheet = flatten([try get("AXSheet", "")])
        let content = sheet.map(label).joined(separator: "\n")
        try expect(content.contains("/private/tmp/mac-cleanup-refresh-preview/cache") && content.contains("Example completed build cache")
                   && !content.contains("/private/tmp/mac-cleanup-refresh-preview/other") && !content.contains("/private/tmp/mac-cleanup-refresh-preview/protected")
                   && content.contains("Moving to Trash alone doesn’t free space."), "Unexpected critical-space review or disclosure")
        guard let move = sheet.first(where: { string($0, kAXRoleAttribute) == "AXButton" && label($0).contains("Move Selected to Trash") }),
              (attr(move, kAXEnabledAttribute) as? NSNumber)?.boolValue == true else { throw CheckFailure("No enabled, reviewed Trash action") }
        if CommandLine.arguments.contains("--confirm-fixture") {
            try press(move) // Reached only for the exact fixture identity and synthetic path above.
            _ = try get("AXStaticText", "Moved to Trash: 1")
            try press(get("AXButton", "Done"))
        } else {
            try press(get("AXButton", "Cancel"))
        }
        _ = try until({ find("AXSheet", "") == nil ? root : nil }, "Critical-space flow failed to dismiss")
        print("PASS: below-1-GB route opened the exact safe review; explicit fixture confirmation or Cancel respected")
        return
    }
    let withLeftovers = CommandLine.arguments.contains("--uninstall-leftovers")
    if CommandLine.arguments.contains("--uninstall") || withLeftovers {
        let name = "Example Notebook", path = "/fixture/Applications/Example Notebook.app"
        let cache = "/fixture/Library/Caches/org.example.notebook", prefs = "/fixture/Library/Preferences/org.example.notebook.plist"
        let support = "/fixture/Library/Application Support/org.example.notebook"
        func checkbox(_ elements: [AXUIElement], _ path: String) throws -> AXUIElement {
            guard let element = elements.first(where: { string($0, kAXRoleAttribute) == "AXCheckBox" && label($0).contains(path) }) else {
                throw CheckFailure("Missing checkbox for \(path)")
            }
            return element
        }
        func openReview() throws -> [AXUIElement] {
            try press(get("AXButton", "Uninstall " + name))
            let sheet = flatten([try get("AXSheet", "")])
            let content = sheet.map(label).joined(separator: "\n")
            try expect(content.contains(path) && content.contains("org.example.notebook")
                       && content.contains("Unchecked items stay") && content.contains("empty Trash"),
                       "Refusing to act on a non-fixture or incomplete uninstall review")
            for path in [cache, prefs, support] {
                let check = try checkbox(sheet, path)
                try expect((attr(check, kAXValueAttribute) as? NSNumber)?.boolValue == false, "Expected unchecked \(path)")
            }
            return sheet
        }
        let first = try openReview()
        try press(checkbox(first, prefs))
        _ = try get("AXButton", "Move App and 1 Item to Trash")
        guard let cancel = first.first(where: { string($0, kAXRoleAttribute) == "AXButton" && label($0).contains("Cancel") }) else {
            throw CheckFailure("Missing uninstall Cancel")
        }
        try press(cancel)
        _ = try until({ find("AXSheet", "") == nil ? root : nil }, "Cancel did not dismiss the uninstall review")
        let second = try openReview()
        if withLeftovers {
            try press(checkbox(second, cache))
            try press(checkbox(second, support))
        }
        let title = withLeftovers ? "Move App and 2 Items to Trash" : "Move App to Trash"
        let confirm = try get("AXButton", title)
        try expect(label(confirm).trimmingCharacters(in: .whitespacesAndNewlines) == title, "Missing exact uninstall confirmation")
        try press(confirm)
        _ = try get("AXStaticText", withLeftovers ? "1 of 2 selected" : "No related files were moved")
        if withLeftovers {
            let details = try until({ windows().first { (attr($0, kAXRoleAttribute) as? String) == "AXDisclosureTriangle"
                && label($0).contains("Selected file results") } }, "Missing selected file result disclosure")
            try press(details)
            _ = try get("AXStaticText", cache)
            _ = try get("AXStaticText", support)
            _ = try get("AXStaticText", "Move not confirmed")
            try expect(find("AXStaticText", prefs) == nil, "Unselected preferences were reported as moved or attempted")
        }
        try expect(find("AXButton", "Uninstall " + name) == nil && find("AXSheet", "") == nil, "Uninstalled fixture still actionable")
        print("PASS: unchecked on open and after Cancel, exact confirmation, \(withLeftovers ? "selected subset and partial receipt" : "bundle-only receipt"), removed app no longer actionable")
        return
    }
    if CommandLine.arguments.contains("--cleanup-refresh") {
        let moved = "Example completed build cache", kept = "Example package cache"
        let path = "/private/tmp/mac-cleanup-refresh-preview/"
        let first = try get("AXCheckBox", moved)
        let second = try get("AXCheckBox", kept)
        try expect((attr(first, kAXValueAttribute) as? NSNumber)?.boolValue == false
                   && (attr(second, kAXValueAttribute) as? NSNumber)?.boolValue == false, "Expected a fresh unchecked fixture")
        try press(first)
        try press(get("AXButton", "Move to Trash…"))
        let review = flatten([try get("AXSheet", "")])
        let reviewed = review.map(label).joined(separator: "\n")
        try expect(reviewed.contains(path + "cache") && !reviewed.contains(path + "other") && !reviewed.contains(path + "protected")
                   && reviewed.contains("1 item ·"), "Refusing to confirm anything except the single synthetic fixture move")
        guard let confirm = review.first(where: { string($0, kAXRoleAttribute) == "AXButton"
            && label($0).trimmingCharacters(in: .whitespacesAndNewlines) == "Move Selected to Trash" }) else {
            throw CheckFailure("Missing exact reviewed move confirmation")
        }
        try press(confirm)
        _ = try get("AXStaticText", "Moved to Trash: 1")
        try press(get("AXButton", "Done"))
        _ = try until({ find("AXSheet", "") == nil ? root : nil }, "Done did not dismiss the receipt")
        let remaining = try until({
            guard let browser = find("AXWindow", "Caches & Installers") else { return nil }
            let contents = flatten([browser])
            guard !contents.contains(where: { label($0).contains(moved) }),
                  let row = contents.first(where: { string($0, kAXRoleAttribute) == "AXCheckBox" && label($0).contains(kept) }),
                  (attr(row, kAXEnabledAttribute) as? NSNumber)?.boolValue == true else { return nil }
            return row
        }, "After Done, the moved row remained, or the untouched row was missing or disabled")
        try expect((attr(remaining, kAXValueAttribute) as? NSNumber)?.boolValue == false, "Remaining candidate was unexpectedly selected")
        try press(remaining)
        _ = try until({
            guard let row = find("AXCheckBox", kept), (attr(row, kAXValueAttribute) as? NSNumber)?.boolValue == true,
                  find("AXCheckBox", moved) == nil, find("AXSheet", "") == nil else { return nil }
            return row
        }, "Remaining candidate could not be selected independently")
        print("PASS: one simulated move → receipt Done → moved row gone and untouched row selectable without manual rescan")
        return
    }
    if CommandLine.arguments.contains("--session-restore") {
        _ = try get("AXStaticText", "Moved to Trash: 2")
        try press(get("AXButton", "Review Restore (2)"))
        let sheet = flatten([try get("AXSheet", "")]).map(label).joined(separator: "\n")
        for name in ["first", "second"] {
            try expect(sheet.contains("/fixture/Trash/" + name) && sheet.contains("/fixture/source/" + name), "Missing exact restore pair")
        }
        _ = try get("AXButton", "Restore Reviewed Items")
        try press(get("AXButton", "Cancel"))
        _ = try until({ find("AXSheet", "") == nil ? root : nil }, "Restore review did not cancel")
        _ = try get("AXButton", "Review Restore (2)")
        print("PASS: session history -> read-only preflight -> exact source/destination review -> cancellation")
        return
    }
    if CommandLine.arguments.contains("--system-data") {
        _ = try get("AXHeading", "Measured locations")
        _ = try get("AXStaticText", "3 MB")
        _ = try get("AXStaticText", "1 MB")
        _ = try get("AXHeading", "No complete size")
        _ = try get("AXStaticText", "unreadable")
        try expect(find("AXStaticText", "build/nested") == nil && find("AXButton", "Move to Trash") == nil,
                   "System Data double-counted a nested scope or offered cleanup")
        // Both actions replace their accessibility subtree; assert the resulting
        // state even if the original element is already invalid on return.
        let reveal = try get("AXButton", "Reveal build in Finder")
        _ = AXUIElementPerformAction(reveal, kAXPressAction as CFString)
        let okay = try get("AXButton", "OK")
        _ = AXUIElementPerformAction(okay, kAXPressAction as CFString)
        _ = try until({ find("AXButton", "OK") == nil && find("AXHeading", "Measured locations") != nil ? root : nil },
                      "Finder fallback did not dismiss")
        print("PASS: ranked measured scopes, unknown size, no nested duplicate, safe missing-folder Finder action")
        return
    }
    if CommandLine.arguments.contains("--ready-watch-banner") {
        let sheet = flatten([try get("AXSheet", "")]).map(label).joined(separator: "\n")
        try expect(sheet.contains("/private/tmp/mac-cleanup-preview/other") && !sheet.contains("/private/tmp/mac-cleanup-preview/cache"),
                   "Notification did not open exactly the watched item")
        try press(get("AXButton", "Cancel"))
        print("PASS: native alert opened a fresh, one-item review; cancelled")
        return
    }
    if CommandLine.arguments.contains("--ready-watch") {
        try press(get("AXButton", "Notify When Ready"))
        try press(get("AXButton", "Stop Watching"))
        _ = try get("AXButton", "Notify When Ready")
        try press(get("AXButton", "Done"))
        _ = try until({ find("AXSheet", "") == nil ? root : nil }, "Receipt did not close")
        print("PASS: opt in, cancel the watch, and close the receipt without cleaning")
        return
    }
    if CommandLine.arguments.contains("--planner") {
        // LaunchServices can report a running process before SwiftUI exposes its first window.
        _ = try until({
            if let window = find("AXWindow", "Overview") { return window }
            return find("AXButton", "Open Mac Cleanup") ?? (try? extras())
        }, "Planner fixture did not expose a window or its menu-bar control")
        if find("AXWindow", "Overview") == nil {
            if find("AXButton", "Open Mac Cleanup") == nil { try press(extras()) }
            try press(get("AXButton", "Open Mac Cleanup"))
            _ = try get("AXWindow", "Overview")
        }
        let disclosure = try until({ windows().first { label($0).contains("Plan for a free-space target")
            && ["AXDisclosureTriangle", "AXButton"].contains(string($0, kAXRoleAttribute)) } }, "Missing space planner")
        if find("AXStaticText", "Additional available space needed: 1 GB") == nil { try press(disclosure) }
        _ = try get("AXStaticText", "Additional available space needed: 1 GB")
        _ = try get("AXStaticText", "this plan falls short")
        try press(get("AXButton", "Review Suggested Items"))
        let review = flatten([try get("AXSheet", "")]).map(label).joined(separator: "\n")
        try expect(review.contains("/private/tmp/mac-cleanup-preview/cache") && !review.contains("/private/tmp/mac-cleanup-preview/protected"),
                   "Planner included the wrong paths")
        try press(get("AXButton", "Cancel"))
        print("PASS: target shortfall, insufficient estimate and recoverable-only review cancellation")
        return
    }
    if CommandLine.arguments.contains("--workspace-growth") {
        _ = try get("AXStaticText", "size change since the first scan after cleanup: +6 MB")
        _ = try until({ windows().first { label($0).contains("2 measured increases") } }, "Missing growth count")
        try press(get("AXButton", "Adjust Retention"))
        _ = try get("AXSheet", "")
        _ = try until({ windows().first { label($0).contains("Demo:QA") } }, "Wrong project editor")
        try press(get("AXButton", "Cancel"))
        try press(get("AXButton", "Review Test Bundles"))
        _ = try get("AXWindow", "Project Test Bundles")
        try expect(find("AXSheet", "") == nil, "Opening the checklist must not confirm a move")
        print("PASS: measured workspace growth and scoped retention / bundle review links")
        return
    }
    if CommandLine.arguments.contains("--retry-review") {
        try press(get("AXButton", "Rescan & Review Unfinished Items"))
        _ = try get("AXStaticText", "1 of 2 previously reviewed items still qualify")
        let review = flatten([try get("AXSheet", "")]).map(label).joined(separator: "\n")
        try expect(review.contains("Example completed build cache") && !review.contains("/private/tmp/mac-cleanup-preview/other"),
                   "Recovery widened its scope")
        try press(get("AXButton", "Cancel"))
        _ = try until({ find("AXSheet", "") == nil ? root : nil }, "Cancel did not dismiss the new review")
        print("PASS: fresh scan presented only the unchanged item; cancel did not apply cleanup")
        return
    }
    if CommandLine.arguments.contains("--staged-presence") {
        for (state, enabled) in [("Still in Trash", true), ("No longer in Trash", false), ("Can’t verify this item", false)] {
            let row = try get("AXCheckBox", state)
            try expect((attr(row, kAXEnabledAttribute) as? Bool) == enabled, "Wrong availability: " + state)
        }
        try press(get("AXButton", "Select All"))
        _ = try get("AXStaticText", "Selected: 1 item")
        try press(get("AXButton", "Delete Permanently…"))
        _ = try get("AXSheet", "")
        let review = flatten([try get("AXSheet", "")]).map(label).joined(separator: "\n")
        try expect(review.contains("/fixture/Trash/ok") && !review.contains("/fixture/Trash/gone")
                   && !review.contains("/fixture/Trash/unknown"), "Review includes the wrong fixtures")
        try press(get("AXButton", "Cancel"))
        print("PASS: receipt states, selective actions and cancel; nothing deleted")
        return
    }
    if trashReceipt || CommandLine.arguments.contains("--receipt-deleted") {
        let sheet = try get("AXSheet", "")
        let contents = flatten([sheet])
        let strings = contents.map(label).joined(separator: "\n")
        let facts = trashReceipt
            ? ["Moved to Trash: 1", "3 GB at last scan", "Items in Trash still use disk space.", "Unchanged", "Before: 20 GB", "After: 20 GB"]
            : ["Permanently deleted: 1", "Already absent: 1", "Already absent — not deleted by this cleanup", "Unavailable", "Before: Not measured", "After: 21 GB"]
        for fact in facts + ["Available space change", "Other apps and macOS"] {
            try expect(strings.contains(fact), "Receipt did not expose: " + fact)
        }
        let buttons = contents.filter { string($0, kAXRoleAttribute) == "AXButton" }
        let permitted = ["Done", "Rescan Before Cleanup"] + (trashReceipt ? ["View Staged Items"] : [])
        let names = buttons.map { label($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        try expect(Set(names) == Set(permitted), "Unexpected receipt actions: " + names.joined(separator: ", "))
        guard let done = buttons.first(where: { label($0).trimmingCharacters(in: .whitespacesAndNewlines) == "Done" }) else {
            throw CheckFailure("Missing Done")
        }
        try press(done)
        _ = try until({ find("AXSheet", "") == nil ? root : nil }, "Done did not dismiss the receipt")
        print("PASS: verified receipt values, read-only actions and dismissal")
        return
    }
    if CommandLine.arguments.contains("--growth") {
        _ = try get("AXStaticText", "Change bars share one scale.")
        for value in ["Fixture growing cache", "Fixture shrinking cache", "+8 MB", "−4 MB", "Unchanged", "New baseline"] {
            _ = try until({ windows().first { label($0).contains(value) } }, "Missing growth fixture value: " + value)
        }
        print("PASS: What Grew exposes the shared scale, both directions, no change, and a new baseline")
        return
    }
    _ = try get("AXWindow", "Project Test Bundles") // cold-start notification handoff
    if find("AXLink", "What Grew") != nil { try press(extras()) }
    if let cancel = find("AXButton", "Cancel"), find("AXSheet", "") != nil { try press(cancel) }
    _ = try get("AXStaticText", "unfinished.xctestproducts")
    _ = try get("AXStaticText", "completion marker")
    _ = try get("AXStaticText", "newest.xctestproducts")
    try expect(find("AXCheckBox", "unfinished") == nil, "Kept bundle was selectable")
    let older = try get("AXCheckBox", "older.xctestproducts")
    if (attr(older, kAXValueAttribute) as? NSNumber)?.boolValue == false { try press(older) }
    _ = try get("AXStaticText", "6 MB in workspace · 2 MB over budget")
    _ = try get("AXStaticText", "Stays")
    _ = try get("AXStaticText", "Selected for Trash · 2 MB")
    _ = try get("AXStaticText", "Budget · 4 MB")
    _ = try get("AXStaticText", "It does not free disk space")
    try press(older)
    _ = try get("AXStaticText", "7 MB in workspace · 3 MB over budget")
    _ = try get("AXStaticText", "Selected for Trash · 1 MB")
    let oldest = try get("AXCheckBox", "oldest.xctestproducts")
    try press(oldest)
    _ = try get("AXStaticText", "8 MB in workspace · 4 MB over budget")
    let empty = try get("AXButton", "Review 0 Bundles")
    try expect((attr(empty, kAXEnabledAttribute) as? NSNumber)?.boolValue == false, "Empty review was enabled")
    try press(oldest)
    try press(get("AXButton", "Review 1 Bundle"))
    _ = try get("AXSheet", "")
    _ = try get("AXStaticText", "/MobileBuildMCP/workspaces/Demo:QA/test-products/oldest.xctestproducts")
    try press(get("AXButton", "Cancel"))
    _ = try get("AXButton", "Review 1 Bundle")
    print("PASS: alert → scoped checklist → narrower review → cancel")
    _ = try until({ find("AXSheet", "") == nil ? root : nil }, "Scoped review did not dismiss")
    if find("AXLink", "What Grew") == nil { try press(extras()) }
    _ = try get("AXLink", "What Grew")
    _ = try get("AXStaticText", "20 GB free")
    _ = try get("AXMenuButton", "More")
    if let scan = find("AXButton", "Scan Now") { try press(scan) }
    try press(get("AXButton", "Review Safe Items"))
    _ = try get("AXSheet", "")
    _ = try get("AXStaticText", "/XcodeBuildMCP/workspaces/Demo:QA/test-products/oldest.xctestproducts")
    try press(get("AXButton", "Cancel"))
    print("PASS: menu-bar icon → safe review across workspaces → cancel")
}
do { try run() } catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
