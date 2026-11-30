# Mac Cleanup

## Your coding agents shouldn’t get the last gigabyte.

Mac Cleanup is a local, native macOS storage inspector and safety-first cleanup
app. It combines a guided safe-clean flow with deep developer cleanup and
size-first storage discovery. The existing Xcode/MobileBuildMCP/Codex safety
engine remains the foundation; version 2 expands it to the rest of the Mac.

## Install the developer prerelease

[Download Mac Cleanup 2.14.0 for macOS](https://github.com/mauleshVyas/mac-cleanup/releases/download/v2.14.0-beta.1/Mac-Cleanup-2.14.0-universal.dmg) · [Release notes and checksum](https://github.com/mauleshVyas/mac-cleanup/releases/tag/v2.14.0-beta.1)

Requires macOS 14 or later on Apple silicon or Intel. Open the DMG and drag **Mac Cleanup** into **Applications**. This tester build is **ad-hoc signed, not Apple-notarized**. macOS may decline to open it. You can [build from source](#build) instead; you do not need to disable Gatekeeper.

The scanner needs Python 3 (available with the Xcode Command Line Tools). For a first test, run **Scan Now**, open **Quick Cleanup**, try the checkboxes, then **Cancel**. Nothing should move or be deleted.

## Contribute

[Report a bug or suggest a feature](https://github.com/mauleshVyas/mac-cleanup/issues), or fork the repository and open a pull request against `main`. Start with the [contributor guide](CONTRIBUTING.md) and [architecture map](ARCHITECTURE.md).

Mac Cleanup is licensed under the [MIT License](LICENSE). The Xcode scanner is adapted from [Antoine van der Lee’s Xcode Disk Cleanup Agent Skill](https://github.com/AvdLee/Xcode-Disk-Cleanup-Agent-Skill); its [original MIT notice](Support/ThirdPartyNotices.txt) is included in packaged builds.

### What changed in 2.13.1

In **Quick Cleanup** and the other cleanup reviews, uncheck anything you want to keep in place. Use **Deselect All** to start from none or **Select All** to recheck the items in this review. The selected count and size update immediately; nothing can be confirmed with an empty selection. Quick Cleanup still moves files to Trash, not to permanent deletion. If you open **Review Permanent Deletion**, you can uncheck items there too: those items stay recoverable in Trash.

### What changed in 2.13.0

Open the **below-1-GB alert → Review Safe Items** and uncheck anything you want to keep. **Move Selected to Trash** leaves the checked items recoverable. To reclaim space without opening Staged in Trash, choose **Delete Permanently…** instead. The app moves only the checked items to Trash, verifies each move, and shows their exact Trash paths for a final confirmation in the same window. **Cancel** at the first review leaves the files in place; **Cancel** at the final confirmation leaves them in Trash. Other Trash contents are never included. The deletion receipt distinguishes file sizes from the measured change in free space.

### What changed in 2.12.0

With **Settings → Notifications → Low-space warnings** enabled and macOS notification permission granted, Mac Cleanup warns once when available space on your home volume falls below **1 GB (1,000,000,000 bytes)**. It samples capacity about every 30 seconds while running, including with its window closed. The critical warning is independent of the earlier configurable warning and does not wait for a scheduled scan.

Click the banner or **Review Safe Items…**. With a recent scan the notification can name a rebuildable item and its measured size; otherwise it offers a read-only scan. The review suggests items on the affected volume only and rechecks the selection before a move. Cancel leaves them alone. If space has recovered, or no safe candidates can be verified, no cleanup is proposed. Moving items to Trash does not itself reclaim space.

### What changed in 2.11.0

**Applications → Uninstall…** now lists optional related files before anything moves. Each checkbox starts off. Choose a cache, preferences file, or Application Support folder by its exact path and size. The confirmation names how many related items will move with the app. Cancel discards the selection.

The review checks direct bundle-ID matches in the current user’s Library. It does not guess based on an app’s display name, search shared vendor folders, or remove sandbox containers. If you want to keep settings or saved work, leave Preferences and Application Support unchecked. Once the app moves, **Selected file results** shows which selected paths moved to Finder’s Trash and which did not. Moving to Trash does not itself free disk space.

### What changed in 2.10.0

- **Applications → Uninstall…** reviews one app from `/Applications` or `~/Applications`. Check its exact path and bundle identifier, then choose **Move App to Trash**. Cancel leaves it in place. Small apps are included. No app is selected by Quick Cleanup or Select All.
- In the original uninstall flow, only the bundle moved; this remains the default. To recover the app, open Finder’s Trash. Mac Cleanup does not permanently delete app bundles or request administrator privileges. Use the vendor’s uninstaller for apps with privileged helpers or system extensions. Running, changed, Apple and Mac Cleanup bundles are protected.
- After a move to Trash or permanent deletion, the old list clears and a new scan starts automatically. You can close the receipt while it runs. A pending permanent-delete confirmation comes first; cancelling it still refreshes the list without deleting anything from Trash.
- If cleanup skipped a busy, rebuildable file, choose **Notify When Ready** on its receipt. Watches expire after seven days. An idle scheduled scan can send one alert; opening it rechecks the item and shows a new review. Cancel a watch in **Settings → Notifications**.
- **System Data** lists the largest measured locations and separates missing readings from real zeros. The sizes aren't Apple's System Data total or an estimate of what you can reclaim.
- **Cleanup History** keeps 50 local summaries, including observed disk-space changes. Use **Review Restore** on a session to inspect every remaining tracked source and original destination. Existing destinations aren't merged or overwritten.
- To check this Mac's release prerequisites without submitting anything to Apple, run `./scripts/notarize-share.sh --check`. See the [release runbook](Support/Developer-ID-Release.md).

### What changed in 2.9.0

- **Staged in Trash** checks each tracked item's identity. Missing and unverifiable entries stay visible but do not count toward the verified size and cannot be selected for an action.
- After a failed cleanup, **Rescan & Review Unfinished Items…** opens a new review only for unchanged, eligible items. It cannot automatically retry the operation.
- **What Grew → Test bundle growth** compares measured workspace sizes across scans. A gap is not zero. Open the workspace's retention settings or review its eligible bundles without mixing in another project's selection.
- **Overview → Plan for a free-space target** takes a goal in GiB and suggests same-volume rebuildable items. Its estimate is not a promise of physical space. Every move still requires review.

### What changed in 2.8.0

After a cleanup, the receipt shows what moved to Trash and how much available
space actually changed. A folder's size at the last scan is not space freed.
Missing disk readings are labeled; a decrease is shown as a decrease.
After permanent deletion, items already absent are listed separately from
items this run removed. The receipt cannot delete or retry anything.

### What changed in 2.7.1

The project-budget bar now labels what stays, what’s selected for Trash, and
the budget limit. Caches and Project Test Bundles have distinct sidebar icons.
What Grew shows proportional bars for comparable changes while keeping the
exact before, after, and change values. New baselines don't get a bar.
Overview no longer shows an empty usage ring when capacity cannot be measured.

### What changed in 2.7.0

Open a project-budget alert and check or uncheck test bundles to see how large
that workspace would be after the move. The solid bar shows the projected size,
the hatched portion shows the checked bundles, and the vertical mark is the
project budget. The same result is shown in text, including how far under or
over budget you would land. Protected bundles have reason-specific icons and
cannot be selected. **Review** still opens a confirmation; moving to Trash does
not itself free disk space.

### What changed in 2.6.1

Clicking a project-budget notification now opens that project's test bundles
even after the app is already running or its main window has been closed.
Both the banner itself and **Review Test Bundles…** open the checklist; neither
approves a cleanup.

### What changed in 2.6.0

Click the disk icon in the menu bar for live capacity, the largest measured
increase since the previous comparable scan, and a timestamped safe estimate.
**Scan Now** only refreshes findings; **Review Safe Items…** opens the itemized
review in the main window. New or unmeasured locations are not treated as growth.

When a project crosses its configured test-bundle budget, click the notification
or choose **Review Test Bundles…**. The app opens that exact provider/workspace,
refreshing stale results if needed. Uncheck any eligible bundles you want to
keep. **Keeping** lists bundles protected by age, retention, completion, exclusions,
activity, or the budget itself. Review and Cancel never move files. Unrelated
checked items do not enter a project review. No alerts are enabled by this update.

### What changed in 2.5.0

Cleanup is available beside the items you’re working on. Click a checkbox or its
label, use the **Actions** menu, or right-click a row. Checked items have a fixed
action bar showing the count and estimated size, including selections in other
categories. A menu on a checked row acts on the checked group; on an unchecked
row it acts only on that item. Opening or canceling a review changes no files.

For files, **Move to Trash…** leaves them recoverable. **Delete Permanently…**
first asks you to move them to Trash, then asks separately before deleting the
exact verified receipts. Cancel the second step to keep them in Trash. Skipped
items, partial moves or tracking failures stop the handoff. Protected findings
never offer deletion. Simulator-only or mixed selections retain their separate
irreversible-action warnings.

### What changed in 2.4.3

- If Trash history cannot be read, the app pauses cleanup instead of replacing
  recovery records with an empty history. Staged items can be opened without
  completing a new storage scan.
- If saved cleanup settings cannot be read, discovery pauses instead of
  silently dropping exclusions or retention rules. Retry restored settings, or
  explicitly confirm a reset in Settings. Resetting does not clean any files.
- Incomplete size measurements no longer qualify candidates for deletion.
  File identity checks distinguish file length from disk allocation, so an
  unchanged small file is not rejected just because those sizes differ.
- A missing free-space reading no longer discards a successful move receipt
  or invents a disk-space delta. Small measured changes retain their sign
  and show finer units.

## Product principles

- **Safe by default.** Smart Cleanup contains only known regenerable data from
  inactive apps and tools. Personal files and destructive findings are never
  automatically selected.
- **Explain before deleting.** Every result shows its size, risk, reason,
  location, safety evidence, and regeneration cost.
- **Inspect the whole picture.** Large files, installed apps, Application
  Support, device backups, Mail, Messages, Photos, iCloud data, and Trash help
  explain storage use even when the app will not delete them.
- **Recoverable first.** Ordinary cleanup uses a same-volume move to Trash.
  Permanent deletion is separate and accepts only the reviewed, tracked direct
  children of Trash whose identities still match. An incomplete batch preserves
  completed receipts and explains where it stopped.
- **Fail closed.** Active apps, open handles, changed fingerprints, unknown
  process state, restricted paths, and incomplete build/test artifacts stop or
  lock cleanup rather than weakening a safety check.

## Interface

The native SwiftUI app uses a resizable macOS sidebar:

- **Overview** — disk gauge, safe/review/protected totals, top opportunities,
  and category cards.
- **What Grew** — local scan comparisons by measured location, project, and
  category, with explicit baseline dates and coverage limits.
- **Smart Cleanup** — only currently recommended regenerable candidates.
- **Developer** — Xcode, simulators, MobileBuildMCP/XcodeBuildMCP, CocoaPods,
  and project build artifacts.
- **Caches & Installers** — known package-manager, browser, media, Codex, Xcode,
  and old installer data.
- **Logs** — app, Xcode, simulator, MCP, and Codex diagnostics with active-writer
  protection.
- **Applications** — review one standalone app for a move to Finder’s Trash. Related Library items are optional and start unchecked.
- **Large Files / System Data** — size-first inspection with
  Finder reveal; personal/app-owned data remains report-only.
- **Protected** — every measured preserve-class item in one place.
- **Scan Guidance** — blocked conditions, incomplete measurements, and safe
  next steps; explanations never authorize cleanup.
- **Staged in Trash** — recoverable cleanup history and separately confirmed
  permanent deletion.

Search, safety filters, within-category sorting, keyboard commands,
context-menu Finder reveal, and accessibility labels are included. The
category-level **Select Safe** and **Select All** add only the matching visible
results without changing existing selections. Overview’s **Select Safe
Cleanup** replaces the whole selection with recommended items only.

## Scanner coverage

### Actionable when safe

- Xcode DerivedData, documentation caches, completed test clones, diagnostics,
  stale simulator devices/runtimes, CocoaPods, and validated old installers.
- MobileBuildMCP/XcodeBuildMCP completed test products, DerivedData, logs, and
  completed result bundles. Completion markers and a minimum age protect live
  artifacts.
- Codex cache/log/temp paths, but only after Codex quits and a fresh scan.
- Known Homebrew, npm, Yarn, pnpm, pip, Gradle, Chrome, Edge, Firefox, and
  Spotify caches, but only while the owning tool is not detected.
- Closed historical application-log paths and old disk-image/package installers
  are review-first rather than Smart Cleanup defaults.

### Inspection-only

- Large personal files discovered through Spotlight metadata.
- Large installed applications and Application Support directories.
- iPhone/iPad backups, Mail, Messages, iCloud Drive local data, Photos libraries,
  user Trash, distributed/newest/uncertain archives and their dSYMs, signing assets, custom or unknown DocSets, current DeviceSupport, selected/current
  runtimes, MobileBuildMCP verification evidence, and Codex user/configuration
  data.

The automatic scan never blindly recurses through the home folder or source
repositories. Spotlight-backed discovery avoids opening cloud-backed Downloads,
Desktop, and personal documents. The command-line engine retains `--scan-root`
for an explicitly bounded project-local `.build` or `.derived-data` audit.

### Reviewing Xcode storage (2.14)

- The scan checks both `~/Library/Developer/XcodeBuildMCP/workspaces` and `~/Library/Developer/MobileBuildMCP/workspaces` automatically. Developer lists discovered items, not every provider: an empty workspace doesn't produce a cleanup row.
- In **Settings → Xcode**, optionally choose dedicated DerivedData and Archives locations, then **Scan Now**. Defaults stay enabled. The selected folder itself is never a cleanup item. Overlapping or redirected roots are rejected; locations on a different filesystem from the home Trash are inspection-only. CLI equivalents: `--derived-data-root` and `--archives-root`.
- In **Developer** storage, open a recognized project's DerivedData row and choose **Review Project DerivedData…**. This is a manual Trash action, not a Quick Cleanup recommendation. Xcode or build activity blocks it. Expect a rebuild, reindex and possible dependency downloads. Unrecognized custom layouts and shared compiler caches are not cleanup targets.
- Versioned documentation caches are compared numerically among siblings, including Apple-namespaced layouts. Old device-log artifacts are reviewed individually, not as an entire log directory; newest/current, unknown and in-use diagnostics are not offered. Deleting history does not recreate the old crash reports.
- macOS DeviceSupport is included. Archives are compared within the same app and storage location. Even for a superseded archive, lack of a local Organizer record does **not** prove it was never shipped from CI or another Mac. Keep the archive if you might need its symbols.

## APFS and “System Data” limits

Candidate sizes are logical and may overlap because of APFS clones, hard links,
shared runtime assets, snapshots, and purgeable storage. Moving data to Trash on
the same volume does not reclaim physical space. Mac Cleanup samples live free
space and compares readings around permanent deletion; it does not claim
restricted, purgeable, or snapshot-only space as directly recoverable.

Full Disk Access can make more storage measurable, but it does not make protected
personal data eligible for Smart Cleanup.

## Build

```bash
./scripts/build-app.sh
```

The script compiles a release build, generates a multi-resolution ICNS from
`Support/AppIcon-1024.png`, bundles the Python safety engine, ad-hoc signs the
app, and creates `dist/Mac Cleanup.app`.

### Share with another Mac

```bash
./scripts/build-app.sh --share
```

Share the ZIP path printed by the script. It packages `Mac Cleanup.app` for
Apple silicon and Intel with a macOS 14 deployment target. Unzip it on the
receiving Mac and move the app to Applications. Scanning requires a working
Python 3; the Xcode Command Line Tools can provide it.

This creates an ad-hoc-signed testing copy without replacing the installed app.
It is not notarized, so macOS may block it on first launch. For recipients who
trust this exact copy, see [Apple's guidance on opening unnotarized apps](https://support.apple.com/en-us/102445).
For direct distribution without the unnotarized-software warning, use a
[Developer ID Application signature and Apple notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/).
The [Developer ID release runbook](Support/Developer-ID-Release.md) covers the
separate command that submits to Apple and verifies the final ZIP.

## Test

```bash
python3 -m unittest discover -s Tests/ScannerTests -p 'test_*.py'
swift test
```

## Use

While Mac Cleanup is running, the menu bar shows free disk space even when
the main window is closed. It refreshes capacity about every 30 seconds
without starting a scan. Opening the popover refreshes capacity only. Open
**More** for Settings, staged Trash, scheduling controls or Quit.

Choose **Review Safe Items…** in the popover to review rebuildable,
fingerprinted items only. When results are missing or two minutes old, the
popover offers **Scan Now** instead. The **⌘⇧K** command in the app can scan
and then open a review. Neither review includes unrelated manual
selections, and nothing moves until you choose **Move Safe Items to Trash**.
The moved files still occupy space until separately and permanently deleted.

1. Open Mac Cleanup and let the read-only scan finish.
2. Start with **Smart Cleanup**, or inspect a category and expand any row for
   exact safety evidence.
3. Check one or more items, or use **Select Safe** or filtered **Select All**.
4. Choose an action in the bottom bar, or right-click a row. Review the names,
   paths and sizes before confirming. A mixed selection lists simulator items
   separately and requires additional confirmation.
5. To keep files recoverable, stop after moving to Trash. To restore or
   permanently delete later, use a row’s **Actions** menu in **Staged in Trash**.

## Convenience and retention (2.2)

Open **Settings…** from the app or menu bar, or use **⌘,**.

- **General:** show free space or just the drive icon; optionally launch at
  login using macOS Login Items. Registration errors and required system
  approval are shown instead of pretending the preference succeeded.
- **Scheduled checks:** off by default. Choose a 1–24 hour interval while
  the app is running. A check waits until the app is in the background with no
  selections or review open, then verifies developer tools are idle. Checks
  are read-only and never bring up a cleanup approval automatically. Sleep and
  busy tools can delay checks; this is not a background daemon or auto-deleter.
- **Storage notifications:** off by default; enabling explicitly requests
  macOS alert permission. Choose the free-space threshold and notification
  cooldown. Notifications can report low space or a completed scheduled scan's
  opportunities. Permission is checked before delivery, the cooldown survives
  relaunch, and an unavailable capacity reading never becomes a zero-space alert.
- **Test Bundles:** by default retain the newest two completed test-product
  bundles per MCP workspace and suggest other completed bundles only after
  24 hours. Configure the count and age independently. Incomplete/recent
  artifacts stay protected; the retention policy is checked again before each
  approved move. The setting does not delete anything or apply to result-bundle
  evidence. CLI callers without policy flags keep the earlier one-hour/no-count
  discovery behavior.
- **Exclusions:** choose folders in Settings or use a result's **Never Suggest
  This Location** context action. A containing cleanup candidate is excluded
  too, so deleting a parent cannot defeat an exclusion. Changes invalidate the
  old cleanup approval and require a fresh scan.

The dashboard and menu bar share one capacity sample, refreshed about every
30 seconds and after cleanup. Scan estimates have a completion timestamp.
Candidate/Trash sizes remain logical estimates; the result after permanent
deletion reports signed observed free-space change, which other disk activity
can also affect.

**Restore…** shows a new receipt's recorded original location before acting.
Restore checks the item's identity and active usage, refuses symlinked/missing
parents or an existing destination, and uses an atomic no-overwrite move. It
does not merge folders, recreate parents, or restore outside the user's home.
Older receipts without an original location remain usable for exact deletion
or Finder inspection, but cannot be restored automatically. Staged items are
grouped by cleanup session (older receipts by date). Restore does not free space.

These controls use native [Settings](https://developer.apple.com/documentation/swiftui/settings),
[SMAppService login registration](https://developer.apple.com/documentation/servicemanagement/smappservice),
and [contextual notification authorization](https://developer.apple.com/documentation/usernotifications/asking-permission-to-use-notifications).
macOS can require separate approval for login startup or notification delivery.

Keyboard shortcuts: **⌘R** rescan, **⌘⇧A** replace the selection with safe
items, **⌘⇧D** clear the selection, and **Escape** leave a review without acting.

Audits and cleanup results continue to use the stable support directory at
`~/Library/Application Support/Xcode Cleanup/Audits/` so existing cleanup
history and staged identities remain available after the version 2 rename.

## App icon

The original raster icon was generated with the built-in image generation tool
for this project. The final prompt requested a premium macOS icon combining a
layered storage disk with a single cleanup sparkle, using graphite, indigo,
teal, and electric-blue materials, with no text or third-party marks.

## Reliable checks, growth, and project budgets (2.3)

Scheduled checks retain their due time across relaunches. The Overview,
General Settings, and menu bar show the current status and next eligible check;
Overview/Settings also show the last attempt and successful scan. Busy developer
tools or failures retry after five minutes, not after the full interval. A
successful scan—including a manual scan—starts the next configured interval.
One-hour pause/resume affects scheduled scans only, not notifications. Checks
remain read-only and wait for the app to be in the background with no selection,
review, editor, or operation active. They do not wake a sleeping Mac or run after
Quit; an overdue check is considered on the next running timer tick.

**What Grew** starts with a real baseline, not fabricated historical data.
Choose another successful scan and switch between Locations, Projects, or
Categories. Larger changes appear first, with current size breaking ties; tiny
nonzero changes retain byte/KB precision. MCP test-products, DerivedData, and logs have measurements independent
of cleanup eligibility; other rows reuse successfully measured audit locations.
Only matching paths/categories on the same host/home contribute to deltas and
group totals. New paths are new baselines; absent, excluded, or unreadable paths
are not assumed to have shrunk to zero. Parent/child overlap is removed. These
measurements are not whole-disk totals and do not prove physical space recovery.
Additional global DerivedData/log discovery is bounded and reports truncation.

History stays in `~/Library/Application Support/Xcode Cleanup/storage-history.json`
(up to 60 snapshots, 2,000 rows per snapshot, a 16 MB file limit). History errors
are visible. An unreadable history file is preserved rather than overwritten.
Existing cleanup receipts are separate and unchanged by this feature.

In **Settings → Project Budgets**, each discovered MobileBuildMCP/XcodeBuildMCP
workspace can override retained completed-bundle count and minimum age, plus an
optional test-product size target. Workspaces appear largest-first and can be
searched by name or provider. With no size budget, existing age/count
behavior is unchanged. With a budget, only enough of the oldest eligible
completed bundles are suggested to reach the target. Retained, recent,
incomplete, excluded, or actively used data cannot be sacrificed to meet it.
Usage includes unknown/incomplete siblings, so the UI can explain an unmet
target. A failed/partial measurement never authorizes budget-based cleanup.
Budget suggestions still require exact item review and approval, and live
policies are rechecked before every approved move. Sizes are logical estimates.

Rules are isolated by provider and workspace (including colon-containing names).
Resetting a project returns it to the global defaults. New preferences decode
older settings without resetting enabled checks or notifications. A malformed
project rule blocks scanning/new cleanup reviews and must be explicitly reset;
valid unrelated preferences and exclusions are retained.

Scanner clients can pass `--test-products-project-policies` as a JSON dictionary
keyed by `mobilebuildmcp:<workspace>` or `xcodebuildmcp:<workspace>`. Each value has
`keep_latest`, `minimum_age_hours`, and `maximum_bytes` (positive bytes or explicit
null). Audit metadata includes `test_product_workspaces`, `storage_measurements`,
and `measurement_warnings`; none of these arrays grants mutation authority.

## Scan control, guidance, and smarter alerts (2.4)

Full scans and scoped rechecks show the scanner's current stage and elapsed
time. **Cancel Scan** stops only that read-only scan's owned process group.
Quitting also stops owned scanner processes and prevents late workers from
starting. Moving, restoring, and permanently deleting reviewed items are not
cancellable through this control. The previous successful results remain
available to inspect during/after cancellation or failure, but selection and
cleanup review require a new successful full scan. Late cancelled completions
cannot replace results, create history, or send opportunity alerts. An accepted
mutation invalidates the prior scan even if it subsequently fails.

**Scan Guidance** separates active-app/unknown-activity blockers, retained or
recent test products, missing completion markers, exclusions, and incomplete
size measurements. **Check Again** runs only the relevant read-only scanner
group (or a validated exact measurement path); it does not run cleanup or
establish fresh cleanup authority. Related rows link to Finder, project rules,
exclusions, or Full Disk Access Settings. The app never grants permissions,
quits another app, or weakens protection for you. Some groups contain multiple
related locations, so rechecking one row can refresh other rows in that group.

In **Settings → Notifications**:

- Low-space warnings, cleanup suggestions, and project-budget alerts have
  separate switches. Existing enabled notifications stay enabled; new budget
  alerts are opt-in. Enabling the master switch still uses macOS authorization.
- Configurable early low-space warnings and suggestions have independent persisted cooldowns. The separate below-1-GB warning fires once per low-space episode and rearms only after a measured recovery to at least 1 GB.
  Low-space warnings do not require a scan and bypass routine quiet hours.
  Unknown free space never becomes a zero-space warning.
- Suggestions require a fresh, complete, accepted scheduled scan and a
  configurable minimum eligible size (initially 1 GiB). Manual, cancelled,
  failed, stale-policy, and scoped recheck results cannot send suggestions.
- Budget alerts require two comparable measurements crossing from at/below
  the configured budget to above it. An initial over-budget measurement is a
  baseline, not a crossing. Missing/unknown measurements and policy changes
  reset comparison; successful delivery consumes the pending crossing.
  Remaining above budget does not repeatedly alert; recovery below budget
  rearms it. There is no automatic deletion.
- Optional local-time quiet hours suppress suggestions and budget alerts;
  overnight ranges are supported. Equal start/end times disable the interval.
  Quiet hours are initially off, with 22:00–08:00 ready to configure.
- **Preview Alerts Due Now** evaluates the policy without sending a
  notification or consuming a cooldown. Actual delivery still requires macOS
  permission and OS presentation settings.

Verification for 2.4.0 build 12: 83 Swift tests (core and injected app-model
tests) plus 62 Python scanner tests. Native packaged-app checks cover cancellation,
stale-result protection, scoped rechecks, Settings/Finder links, notification
toggles/pickers/preview, and quit during a scan. Mutation tests use isolated
fixtures; notification-delivery tests use fakes. No real cleanup was submitted.
Spoken VoiceOver, real notification banner presentation, Intel execution, and
cross-Mac Gatekeeper acceptance are not established by these checks. Packaging
remains universal/ad-hoc signed with the existing Python 3 requirement.

## Busy-file cleanup results (2.4.1)

Files in use are an expected safety outcome, not a reason to force-quit another
app. Discovery now applies open-handle and process-path protection to every
filesystem Trash candidate, including CoreSimulator logs. Known-busy paths are
protected and cannot be selected. Failed activity inspection also protects
paths; an unknown result is never treated as evidence that a path is idle.

The cleanup review explains that an approved Trash item which becomes busy
after scanning will be skipped while other approved items can continue. The
app explicitly opts into the scanner's `--skip-busy` mode; existing command-line
callers retain fail-fast behavior unless they pass that flag. Every selected
item's identity and policy is validated before activity preflight, then checked
again immediately before its move. Changed identities, redirected paths,
policy violations and unverifiable inspections stop the batch. Simulator
deletions do not gain skip-on-refusal behavior or new approval authority.

**Cleanup Results** separates items moved to Trash, permanently deleted,
skipped and not completed, including partial receipts when a later safety
check fails. Skipped paths stay in place and are never retried automatically.
**View Cleanup Results** reopens the last outcome. **Rescan Before Cleanup**
only scans; a new review and approval is required to attempt another cleanup.
**View Staged Items** opens existing receipts without restoring or deleting
anything. Moving to same-volume Trash still does not free disk space.

CoreSimulator services may keep logs open even when the Simulator window is
closed. Leave those logs alone while in use; close the owning app normally or
wait for its work to finish, then rescan. Scoped busy-path checks remain
read-only and cannot refresh cleanup authority. An exact-path recheck does not
remove unrelated guidance entries.

Verification for **2.4.1 build 13**: 89 Swift tests (80 core and 9 app-model/result)
and 87 Python tests, all passing. Coverage includes active-at-scan logs,
late-busy and all-busy batches, unknown inspection, identity changes, partial
receipts, exact approved-ID scope and no automatic retry. Native UI rehearsals
cover all-skipped and partial-failure results, scrolling/accessibility labels,
Return/Escape dismissal, reopening results, staged-item navigation and read-only
rescan. The DEBUG-only `MAC_CLEANUP_QA_RESULT` fixture (`busy`, `mixed`, `stopped`)
uses fake operations, isolated preferences and no production receipt/history
I/O; it is absent from the release executable. The installed release was also
checked against the real active CoreSimulator log without submitting cleanup.
These checks do not establish spoken VoiceOver, all appearance modes, Intel
execution or cross-Mac Gatekeeper acceptance. Signing remains ad-hoc.

## Readable DeviceSupport models (2.4.2)

DeviceSupport rows show verified device model names, for example
**iPhone 15 Pro Max · iOS 27.2 (24B119)** instead of a raw `iPhone16,2` title.
The scanner reads Apple's installed `.simdevicetype` catalog offline, matching
`modelIdentifier` and `representedModelIdentifiers` to `CFBundleName`. It checks
the shared `/Library/Developer/CoreSimulator/Profiles/DeviceTypes` catalog and
legacy platform catalogs inside `/Applications/Xcode.app`. No model lookup is
sent over the network, and no third-party model list is embedded.

OS versions, build numbers and symbol variants remain visible. Expanded evidence
retains the model identifier, and exact paths still support identifier search.
Unknown models, generic symbol sets and conflicting/malformed/missing catalog
entries retain their original labels. Catalog enumeration and plist reads are
bounded, and unavailable naming metadata cannot fail the storage audit.

This changes presentation only: candidate IDs, paths, fingerprints, per-hardware-
model retention, protected states and deletion approvals do not use display
names and are unchanged. Two hardware identifiers with the same friendly name
remain separate cleanup targets. Existing historical reports/receipts are not
rewritten; run a fresh scan to obtain the updated labels.

The reference requested was [DevCleaner for Xcode](https://github.com/vashpan/xcode-dev-cleaner),
whose [release notes](https://github.com/vashpan/xcode-dev-cleaner/releases)
mention device model names. This implementation uses local Apple catalog data,
not DevCleaner source code or a copied device database.

Verification: 97 Python scanner tests plus 89 Swift tests pass. Live installed-app
checks confirm readable titles, both model-name and identifier search, exact-ID
details and unchanged Protected/Review First states. No real cleanup was
submitted. Dark appearance/AX labels were inspected; spoken VoiceOver, Light
appearance, Intel execution and recipient-Mac trust are not established.
