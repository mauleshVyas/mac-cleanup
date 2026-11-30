# Mac Cleanup architecture

Mac Cleanup has two Swift package targets: `XcodeCleanupApp` owns the macOS
interface and coordinates user actions; `XcodeCleanupCore` owns cleanup rules,
execution and persistence. Core never imports the app. The Python scanner is an
offline resource of Core, not a separately installed tool.

| If you are changing… | Start here |
| --- | --- |
| Window lifecycle, scene wiring, navigation or dependency injection | `Sources/XcodeCleanupApp/App/` |
| A specific interaction or screen | `Sources/XcodeCleanupApp/Features/`: Candidates, CleanupReview, Insights, MenuBar, Overview, Scan, Settings or Trash |
| Menu-bar freshness / growth or an actionable project alert | `Features/MenuBar/` and `Features/Notifications/`; budget alert user info contains only an exact workspace ID |
| How browsing scopes, filters, searches or sorts candidates | `Features/Candidates/CandidateQuery.swift` in the app target; the sidebar and browser use the same rules |
| Reusable view components or UI copy | `Sources/XcodeCleanupApp/Shared/Components/` and `Shared/Strings/` |
| Audit identities, approval snapshots or results | `Sources/XcodeCleanupCore/Audit/`, `Review/` and `Execution/` |
| Single application uninstall | `Features/Applications/` owns the review, sheet-local leftover selection, and result display. Core snapshots eligible Library items, rechecks the bundle and reviewed targets, and performs native Trash moves. Installed-app candidates stay preserve/report-only. |
| History, schedules, scan lifecycle or Trash receipts | The matching Core folder: `Storage/`, `Monitoring/`, `Scan/` or `Trash/` |
| Discovery, fingerprints, activity checks or scanner apply behavior | `Sources/XcodeCleanupCore/Resources/xcode_disk_cleanup.py` |
| Scanner reporting, device-name lookup or policy wording | `Sources/XcodeCleanupCore/Resources/cleanup_scanner/` |
| Custom Xcode root validation, archive ordering and guarded project DerivedData | `cleanup_scanner/xcode_locations.py`; both scan and apply enforce these boundaries |
| Versioned documentation and per-version device logs | `cleanup_scanner/versioned_storage.py`; preserve newest, ambiguous and unknown entries |

## Keep presentation separate from permission to act

A critical-capacity notification carries only a category/action, never cleanup paths or approval. `CleanupNotificationState` persists the below-1-GB episode; only actual capacity samples rearm it. `CriticalSpaceRoute` returns a click to the window through the launch handoff and reuses the same-volume `FreeSpacePlan` review. Use the isolated `critical-space-banner` fixture with the verifier’s `--critical-space --banner-action --closed-window` flags to exercise the system action without modifying real files.

All cleanup reviews own a local checkbox selection. The model revalidates the whole displayed source snapshot, then narrows it to exactly the checked IDs, maintaining order and action policy. A checked folder may not contain an unchecked item. The separate permanent confirmation narrows only its own verified receipts; it cannot add a path from the main window or from the rest of Trash. Quick Cleanup remains recoverable-only. Test its actual entry point using the `cleanup-refresh` fixture and `scripts/verify-menu-and-budget.swift --quick-checkboxes`.

The dedicated `criticalSpace` review additionally verifies the current capacity plan. Permanent deletion opens the itemized receipt confirmation in place, never from notification payloads or global selection. Partial, untracked or previously tracked Trash paths cannot advance. Use the `critical-space-permanent` fixture with `--critical-space-permanent`: by default it cancels the final confirmation; add `--confirm-fixture`, `--trash-subset`, or `--cancel-review` for the other outcomes. With `--final-subset --confirm-fixture`, only one of two synthetic receipts is confirmed.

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

Budget responses are navigation, not approval. The app delegate accepts the
budget category's default click or review action. A main-actor handoff keeps
the last launch-time request until a window opener is available, then delivers
live clicks directly without waiting for a SwiftUI scene to update. The app
reopens the single main window. The model defers navigation through other prompts and operations. A
project checklist has its own selection and sends only exact, unique, currently
recommended direct bundle children into the ordinary review. Named keeping
reasons in the audit are diagnostics, not cleanup candidates.

For a native rehearsal, launch a DEBUG app bundle named `Mac Cleanup Fixture.app`
with the separate bundle ID `com.codex.mac-cleanup.budget-fixture` and the
environment variable `MAC_CLEANUP_QA_RESULT=budget-alert`. This uses in-memory
files and a simulated cold-start response. Run `swift scripts/verify-menu-and-budget.swift`
to exercise the two reviews and cancellations via Accessibility. For an actual
system banner, additionally set `MAC_CLEANUP_QA_BANNER=1` and allow notifications
for the fixture. Start the same script with `--banner` immediately before
launching that fixture. In a second run use `--banner-action --closed-window`
to verify the named action reopens the main window. The script only acts on
the exact test notification and cancels before any mutation. Do not use the
production app identity for this test.

For cleanup receipts, run the same isolated DEBUG fixture with
`MAC_CLEANUP_QA_RESULT=receipt-trash` or `receipt-deleted` and pass the
matching `--receipt-trash` or `--receipt-deleted` flag to the verification
script. It checks the readouts and available actions, then dismisses the sheet.
The first fixture models a Trash move with no change in available space; the
second models a permanent deletion, an already absent path and a missing
capacity reading. Neither fixture performs a filesystem cleanup.

## Adding a feature

Start with the feature that owns the behavior. Only move a view or formatter
into Shared when another feature uses it. Keep filesystem rules in Core or the
scanner, not in view code. If adding a Python helper, put it in the bundled
package and verify it works from a copied app using isolated Python.

Run `swift test -j 2` for Swift model, policy and service coverage and
`python3 -B -m unittest discover -s Tests/ScannerTests` for scanner coverage.
Tests of destructive paths use fixtures; never substitute real user data.
The DEBUG `uninstall` fixture supports `--uninstall` (bundle only) and `--uninstall-leftovers`
(select a subset, simulate one changed item, verify the receipt). The `cleanup-refresh` fixture supports `--cleanup-refresh`.
Moves update only in-memory fixture inventories; never use the live app as the target.
Run `./scripts/build-app.sh --share` to check universal packaging and ad-hoc
signatures. This does not install the app or establish notarization.
