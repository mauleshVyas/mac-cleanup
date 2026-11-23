# Mac Cleanup architecture

Mac Cleanup has two Swift package targets: `XcodeCleanupApp` owns the macOS
interface and coordinates user actions; `XcodeCleanupCore` owns cleanup rules,
execution and persistence. Core never imports the app. The Python scanner is an
offline resource of Core, not a separately installed tool.

| If you are changing… | Start here |
| --- | --- |
| Window lifecycle, scene wiring, navigation or dependency injection | `Sources/XcodeCleanupApp/App/` |
| A specific interaction or screen | `Sources/XcodeCleanupApp/Features/`: Candidates, CleanupReview, Insights, MenuBar, Overview, Scan, Settings or Trash |
| How browsing scopes, filters, searches or sorts candidates | `Features/Candidates/CandidateQuery.swift` in the app target; the sidebar and browser use the same rules |
| Reusable view components or UI copy | `Sources/XcodeCleanupApp/Shared/Components/` and `Shared/Strings/` |
| Audit identities, approval snapshots or results | `Sources/XcodeCleanupCore/Audit/`, `Review/` and `Execution/` |
| History, schedules, scan lifecycle or Trash receipts | The matching Core folder: `Storage/`, `Monitoring/`, `Scan/` or `Trash/` |
| Discovery, fingerprints, activity checks or scanner apply behavior | `Sources/XcodeCleanupCore/Resources/xcode_disk_cleanup.py` |
| Scanner reporting, device-name lookup or policy wording | `Sources/XcodeCleanupCore/Resources/cleanup_scanner/` |

## Keep presentation separate from permission to act

The window, menu bar and settings share one `CleanupModel`. Feature views own
their transient UI state. They request operations through the model instead of
running shell commands or changing files. The model's feature extensions expose
related projections and settings, while the coordinator owns mutable scan and
review state. Candidate queries are pure: appearing in a list is not approval.

The coordinator passes reviewed IDs and the audit to `CleanupOperations`;
`CleanupService` is its production implementation. A mutation still requires the
existing fresh-review and identity checks. Scans, rechecks, sorting and reporting
must never grant new cleanup authority. Staged Trash receipts are distinct from
permanent deletion and from measurements of actual free space.

## Adding a feature

Start with the feature that owns the behavior. Only move a view or formatter
into Shared when another feature uses it. Keep filesystem rules in Core or the
scanner, not in view code. If adding a Python helper, put it in the bundled
package and verify it works from a copied app using isolated Python.

Run `swift test -j 2` for Swift model, policy and service coverage and
`python3 -B -m unittest discover -s Tests/ScannerTests` for scanner coverage.
Tests of destructive paths use fixtures; never substitute real user data.
Run `./scripts/build-app.sh --share` to check universal packaging and ad-hoc
signatures. This does not install the app or establish notarization.
