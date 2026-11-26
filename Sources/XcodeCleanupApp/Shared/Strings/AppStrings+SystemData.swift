//  Created by Maulesh Vyas on 26/11/2026.
extension AppStrings {
    static let measuredLocations = "Measured locations"
    static let systemScope = "These are sizes of known locations, not Apple's System Data total or the space you could free. A parent folder includes its children; it appears only once."
    static let outsideScan = "Outside this breakdown"
    static let systemLimits = "APFS snapshots, shared disk blocks, restricted folders and locations outside this scan aren't accounted for here. macOS Storage Settings has its own categories."
    static let unmeasuredLocations = "No complete size"
    static let inspectSizes = "Inspect measured sizes"
    static let readOnlySystemData = "Inspection only. Reveal a location in Finder to see what it contains."
    static let noKnownSizes = "No complete location sizes are available for this scan."
    static let coverageNotes = "Scan limits"
    static func revealLocation(_ name: String) -> String { "Reveal \(name) in Finder" }
}
