//  Mac Cleanup — fixture-only native accessibility smoke test.
//  Created by Maulesh Vyas on 25/11/2026.
//  Requires an already running isolated DEBUG budget-alert fixture, never the installed app.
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
func flatten(_ roots: [AXUIElement], depth: Int = 0) -> [AXUIElement] {
    guard depth < 24 else { return [] }
    return roots.flatMap { [$0] + flatten(attr($0, kAXChildrenAttribute) as? [AXUIElement] ?? [], depth: depth + 1) }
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
func run() throws {
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.codex.mac-cleanup.budget-fixture")
    guard apps.count == 1, let app = apps.first,
          app.bundleURL?.lastPathComponent == "Mac Cleanup Fixture.app" else { throw CheckFailure("Isolated fixture required") }
    try expect(AXIsProcessTrusted(), "Accessibility access is unavailable")
    let root = AXUIElementCreateApplication(app.processIdentifier)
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
    _ = try get("AXWindow", "Project Test Bundles") // cold-start notification handoff
    if find("AXLink", "What Grew") != nil { try press(extras()) }
    if let cancel = find("AXButton", "Cancel"), find("AXSheet", "") != nil { try press(cancel) }
    _ = try get("AXStaticText", "unfinished.xctestproducts")
    _ = try get("AXStaticText", "completion marker")
    _ = try get("AXStaticText", "newest.xctestproducts")
    try expect(find("AXCheckBox", "unfinished") == nil, "Kept bundle was selectable")
    let older = try get("AXCheckBox", "older.xctestproducts")
    if (attr(older, kAXValueAttribute) as? NSNumber)?.boolValue == true { try press(older) }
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
