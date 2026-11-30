# Repository baseline

## Xcode cleanup coverage and safety — 2026-11-30

- [x] Recognize flat and nested versioned documentation caches; retain numerically newest versions, unknown data, and links.
- [x] Review older device-log versions individually without losing current/unknown diagnostics; add macOS DeviceSupport.
- [x] Offer review-only project DerivedData and persist explicit custom DerivedData/Archives roots; validate ownership, overlap, and build activity before moving anything.
- [x] Exercise scanner fixtures, Swift policy and preference tests, the package build, and accessible settings controls without cleaning actual user data.
- [x] Document the behavior and verification limits before handoff.

### Review — Xcode cleanup coverage

- Passed 211 Swift tests and 128 Python scanner tests. Filesystem mutations used disposable fixtures. The native settings fixture exposed both labeled folder pickers, cancellation and removal of a selected custom location; no production settings were changed. Spoken VoiceOver was not tested.
- Extracted the 2.14.0 (28) universal ZIP, checked both executable slices and the ad-hoc signature, compared bundled scanner sources to the checkout, and ran its CLI help. No Intel execution, notarization, publication or installation was performed.
- Both build-MCP workspace roots are already scanned; the Developer section shows artifacts, not empty provider folders. The README now explains the distinction.

## Baseline checklist

- [x] Record the current 2.4.2 app, tests, icon and build script on `main`.
- [x] Split application navigation, browsing, review and overview into feature owners;
  keep shared UI components and display strings distinct from cleanup policy.
- [x] Isolate scanner-domain code, retaining CLI compatibility and offline packaged resources.
- [x] Verify a clean export contains the package inputs and passes both test suites.
- [x] Document module boundaries, accessibility parity and verification results before handoff.

## Review — 2026-11-23

- Local `main` begins at the tagged `v2.4.2` source baseline. The repository is the
  app directory; neighboring audit reports, build products and credentials are not part of it.
- [Architecture and ownership](../ARCHITECTURE.md) identifies feature owners, pure
  browsing rules and the boundary between presenting results and authorizing mutation.
- Clean export: 80 core Swift tests, 12 app Swift tests and 99 Python scanner
  tests passed. The three new parameterized Swift tests cover 14 browsing cases.
- All 13 live view definitions split from the former window file matched the
  baseline after allowing for file-scope visibility. This includes action wiring
  and accessibility modifiers. The unused private progress view was removed.
- The universal ZIP contained both arm64 and x86_64. The extracted scanner
  successfully rechecked a synthetic fixture under isolated Python, created no
  bundle bytecode, and the app still passed strict signature verification.
- No live cleanup, app replacement, interactive UI/VoiceOver test or Intel
  execution was performed for this source reorganization. The package is ad-hoc
  signed, not notarized.

## Correctness review — 2026-11-23

- [x] Trace scan and review lifecycles, outcome reporting and scanner safety.
- [x] Reproduce concrete defects with isolated fixtures and fix at the owning layer.
- [x] Run the regression suites and release packaging without touching real cleanup targets.
- [x] Document confirmed fixes, remaining limits and accessibility impact.

### Findings and verification

- A fixture with broken JSON was read as zero Trash receipts; a write could erase
  the damaged history. Missing and unreadable records are now distinct. The app
  preserves the file, pauses mutations, and offers a read-only retry. A test
  also damages a repaired ledger between review and confirmation.
- A malformed saved preferences blob enabled cleanup with default rules, and an
  unrelated preference edit replaced the blob. Scans and new reviews now stay
  blocked until original settings decode or a separate reset is confirmed.
  A reset keeps the prior blob and does not trigger a scan or cleanup.
- Failed directory measurements could pass as genuine zero-byte identities.
  They now protect affected candidates and block unverifiable revalidation.
  A five-byte unchanged file also falsely failed revalidation on a 4 KiB
  allocation; reporting still uses the estimate while identity uses file length.
- A failed capacity read after a move prevented the scanner from recording that
  move. Receipts now survive and unknown deltas remain unknown. Swift permanent
  deletion also distinguishes missing samples from real zero and displays small
  measured gains and losses without rounding them to zero.
- Passed: 83 core and 18 app Swift tests; 103 Python scanner tests. Universal
  2.4.3 (15) ZIP built, extracted, and passed strict ad-hoc signature verification;
  both executable slices report a macOS 14 minimum. No live user cleanup or
  replacement of the installed app. Recovery UI uses native labeled buttons,
  explicit textual warnings and a cancelable destructive confirmation; spoken
  VoiceOver, pointer/keyboard walkthrough and Intel execution were not verified.

## Selection and contextual cleanup — 2026-11-25

- [x] Trace click, secondary click, keyboard and selection scope in the main window and Staged in Trash.
- [x] Give candidate rows discoverable selection and contextual actions; keep a labeled selection action visible.
- [x] Offer recoverable vs. permanent choices with exact targets, protected-state guards and separate irreversible confirmation.
- [x] Verify interactions and cancellation with fixtures, run both suites and package the release.
- [x] Document the interaction model, accessibility checks and verification limits.

### Interaction review

- Native macOS SwiftUI main window, macOS 14 minimum. Native checkboxes,
  labeled menus and a persistent selection bar provide alternatives to an
  icon-only toolbar or precision secondary click. No extra animation or haptics.
- In the isolated DEBUG selection fixture, checked one row and right-clicked
  another; both reviews named only the clicked file. Escape at the final
  permanent confirmation left its receipt in Trash. Verified that the receipt’s
  context menu offered Restore, Reveal and Delete. With two candidates checked,
  Actions showed the group count, the Trash review listed both, and Escape
  preserved selection. Protected row Actions had no delete command.
- Visual/AX scope: verified native control roles, selected values, menu labels,
  review contents and keyboard cancellation. This was not a spoken VoiceOver
  session, exhaustive keyboard traversal or an Intel runtime test.
- 83 core + 25 app Swift tests and 103 scanner tests passed. The universal
  2.5.0 (16) ZIP passed extraction and strict ad-hoc signature verification.
  Real files were not cleaned and the installed app was not changed.

## Menu-bar popover and project-budget alert review — 2026-11-25

- [x] Trace desktop scenes, notification delivery and the scanner's bundle evidence.
- [x] Replace the status menu with a native popover showing capacity, comparable growth and a freshness-aware review action; retain existing commands.
- [x] Route a budget alert to its exact workspace's test products, with eligible and kept items separated, without granting deletion authority.
- [x] Exercise both flows with isolated fixtures, including accessibility, cancellation, stale data, and unrelated workspaces.
- [x] Document the behavior, verified results and remaining platform limits.

### Verification review

- The 2.6.0 (17) build passed 119 Swift tests (83 core, 30 app Swift Testing, 6 popover XCTest) and 104 Python scanner tests. The universal ZIP was extracted, compared and strictly signature-checked; Intel execution and notarization were not tested.
- On the running macOS fixture, a simulated cold-start notification opened the exact project. Checked items were native checkboxes; kept rows exposed names and reasons, not actions. Unchecked one item, verified the remaining path in the sheet, and cancelled without a mutation. The real status icon opened the panel; the safe review showed both fixture workspaces and could also be cancelled.
- Notification Center registered the actionable category and presented the separate fixture identity's permission request. A real banner click still needs that user's authorization; the simulated response and rendered checklist were verified independently. No real storage was scanned, moved or deleted and the installed app was not replaced. No custom motion, sound or haptics; spoken VoiceOver was not tested.

## Real Notification Center response — 2026-11-25

- [x] Verify permission and reproduce the real banner click against the packaged, isolated fixture.
- [x] Identify and repair the response handoff without changing the cleanup rules.
- [x] Verify native default and named actions, accessibility, scoped selection and cancellation; run regressions.
- [x] Document the result and any remaining limits.

### Verification review

- On 2.6.0, Notification Center delivered the default click to the authorized fixture, but it remained on Overview. A later in-app rehearsal also failed: changing the delegate's published request did not reliably invoke the scene observer. The OS response now routes directly once the window opener is attached; early responses are buffered.
- On the patched fixture, the default banner click opened Demo:QA. A second real banner's named action reopened the deliberately closed main window. In both runs a kept bundle was not selectable, narrowing the review yielded the exact MobileBuildMCP path, and cancelling performed no cleanup. The separate menu-bar review and its cancellation also passed both times.
- 120 Swift tests passed (83 core, 31 app Swift Testing, 6 app XCTest) and all 104 scanner tests passed. The universal 2.6.1 (18) ZIP passed extraction, byte comparison, and strict ad-hoc signature verification. The real click was verified on this Mac using a separate fixture identity and synthetic files; a real notification launching a fully terminated app and spoken VoiceOver were not exercised.

## Workspace budget preview and installed release

- [x] Add a live after-move workspace projection and explain why each protected bundle is kept, without changing eligibility.
- [x] Verify arithmetic, accessibility, checkbox-to-review behavior and cancellation with fixture data; run regressions.
- [x] Package and verify the universal app, preserve the previous install, then replace it. Check real distribution prerequisites.
- [x] Document the result, recovery path, and any unverified release or accessibility steps.

### Verification review

- On retry the volume had 10 GiB available. 83 core Swift tests, 32 app Swift Testing tests and 6 app XCTest tests passed, plus all 104 Python scanner tests. Budget projection cases include below, at and above budget, no selection, inconsistent totals and unsigned integer limits.
- From the isolated native fixture, the projected workspace changed from 6 to 7 to 8 MB as the two boxes were unchecked. With neither checked, Review was disabled. Kept items exposed readable reasons but no checkboxes. With one item checked, the confirmation named its exact path; both this and the menu-bar safe review cancelled without applying changes. Repeated via a real Notification Center named action after closing the fixture window. These checks used accessibility roles and values, not spoken VoiceOver.
- The arm64/x86_64 2.7.0 (19) archive is in `dist/share.AK1JZg/`. Both slices declare macOS 14.0 minimum. Strict signatures passed and the installed executable matched the archive. The installed 2.4.2 (14) was preserved, then atomically exchanged; 2.7.0 launched from /Applications with a window. Rollback: quit Mac Cleanup and restore the app from `dist/install-270.VhY9bN/Mac-Cleanup-2.4.2-build14-backup.zip` (extracted, compared and signature-checked). No cleanup of user data was performed.
- Release signing is separate. The optional notarization command passed syntax, help, and argument-rejection checks. No valid Developer ID Application identity is available on this Mac: the local release is ad-hoc signed, not notarized. No submission, recipient-Mac launch, Intel runtime test or macOS 14 runtime test was performed.

## Private GitHub repository

- [x] Check the existing Mac Cleanup Git history for files that should stay local.
- [x] Create the empty private GitHub repository in the signed-in account and set it as `origin`.
- [x] Authenticate Git and publish the existing branch without rewriting its history.
- [x] Verify the private visibility and matching remote commit, then document the repository and local setup.

### Verification review

- GitHub created `mauleshVyas/mac-cleanup` as a private repository without starter commits. The first push preserved all 14 existing commits. The remote default branch and local upstream are both `main`, and Git returned the same tip for both.
- This checkout uses a dedicated SSH deploy key for this repository only. To revoke this Mac's key, use **Settings → Deploy keys → Mac Cleanup — this Mac**. Other machines should use their own GitHub credentials.
- Only tracked files were pushed. Build products, rollback backups, real scan receipts, and local credentials remain outside the published history. Review history, ownership, and licensing separately before any public release.

## Graphics clarity and storage display review

- [x] Explain the budget bar in-place with real values, and give Caches a distinct sidebar symbol without changing navigation or cleanup rules.
- [x] Review nearby measurement and display edge cases, reproduce bugs with tests, and fix the smallest owning code.
- [x] Add comparable growth bars to What Grew, retaining exact values and leaving new baselines uncharted.
- [x] Run native fixture and accessibility checks plus the Swift and scanner suites; verify the packaged app.
- [x] Document verification and limits, then commit each change locally without pushing.

### Verification review

- The earlier Dock icon is unchanged at the user's request; the rebuilt app's ICNS matches the installed 2.7.0 bundle byte for byte. The alternate icon archive is a retired local preview, not a release artifact.
- Ran 125 Swift tests (84 core, 35 app Swift Testing, 6 app XCTest) and 104 scanner tests. Cover missing or contradictory capacity, a genuinely empty or full disk, both directions of growth on the same scale, unchanged items, new baselines, and matched folders without project ownership.
- The isolated native fixture exposed growth, shrink, unchanged, and new-baseline values through accessibility. The real Notification Center action reopened the closed fixture and showed the live budget legend. Both the scoped and menu-bar cleanup reviews were cancelled; no data was moved or deleted. Spoken VoiceOver was not exercised.
- The universal 2.7.1 (20) ZIP is in `dist/share.d0QX9K/`. Checked the extracted bundle's strict signatures and both architecture slices. Fixed the optional notarization script's failing architecture gate and verified it accepts the universal executable and rejects a thin one. No notarization, live cleanup, or replacement of the installed 2.7.0 app was performed.
- Next visualization candidate: cleanup receipts that clearly distinguish recoverable items in Trash, permanent removals, and measured free-space change. Do not put logically overlapping APFS sizes into a whole-disk stacked chart.

## Cleanup receipts

- [x] Trace both cleanup paths and model only confirmed outcomes and genuine capacity readings.
- [x] Show what moved to Trash, what was permanently removed, and how available space changed in a native, accessible receipt.
- [x] Test mixed, partial, missing, unchanged and decreasing measurements; verify the receipt and dismissal in an isolated app fixture.
- [x] Document checks, limitations and packaging before local handoff.

### Verification review

- 128 Swift tests (85 core, 37 app Swift Testing, 6 XCTest) and 104 Python scanner tests passed once writable space was available. The service regression test uses temporary files; an unrepresentable logical total no longer interrupts reporting of confirmed deletions.
- Both receipt fixtures passed native accessibility checks for readouts, allowed buttons and dismissal: a 3 GB Trash move on an unchanged volume, and a permanent deletion with one already-absent item and one missing disk reading. No spoken VoiceOver session, real permanent deletion, or Intel runtime test was performed.
- Built 2.8.0 (21) at `dist/share.uffMt8/Mac-Cleanup-2.8.0-universal.zip`. Verified the extracted app's ad-hoc signature, arm64 and x86_64 slices, macOS 14.0 minimum in both, and original installed icon byte for byte. No notarization, install or push.

## Next release roadmap — one verified feature per commit

1. [x] **Live Trash receipts.** Tracked names are checked without following symlinks on opening the view, reactivation, manual recheck, review and confirmation. Missing/unverified records remain visible but never increase actionable totals. Verified with 137 Swift tests and a native accessibility fixture: Select All included only the confirmed present item, and Cancel dismissed the exact-path review. No real Trash operation or spoken VoiceOver test.
2. [x] **Recover a failed selection.** Only explicitly unresolved safe items from a failed receipt can enter a new review, after a different audit in the same host/home and policy matches their path and full fingerprint. Completed, skipped, ambiguous and changed items are excluded. All 142 Swift tests passed; the native fixture opened a fresh 1-of-2 review and cancelled it without a second apply.
3. [x] **Recurring workspace growth.** What Grew now exposes up to eight same-host/home test-product readings per provider/workspace. Missing readings break comparisons; the first measured scan after a confirmed move can establish a baseline, not an estimate of bytes deleted. Links open the exact workspace's bundle review and retention editor. Baseline markers awaiting their first scan are memory-only; recorded markers persist. All 148 Swift tests passed, and an isolated native fixture verified the measured +6 MB, two increases, retention sheet cancellation and scoped review navigation.
4. [x] **Free-space goal planner.** Overview accepts a total free-space target in GiB, distinguishes the shortfall from logical-size estimates, and offers a separate itemized review. Suggestions filter to identified regenerable data on the home volume, reject overlaps/aliases and favor cheaper rebuilds. Capacity is rechecked at confirmation; an already-met goal cannot move the original plan. All 154 Swift tests, 104 scanner tests and four native fixture workflows passed. The AX harness now avoids menu cycles and handles an already-open planner.
5. [x] **Notify when review is possible.** A typed busy skip offers a seven-day watch for exactly one safe filesystem item; Settings lists and cancels watches. An accepted idle scan rechecks identity and policy; a delivered notification opens a separate fresh scan and one-item review. No automatic retry. All 166 Swift and 104 scanner tests passed. Two native fixture workflows verified opt-in/cancel and a real Notification Center “Review Item” action after closing the main window; the resulting review was cancelled. No real cleanup or spoken VoiceOver test.
6. [x] **System Data breakdown.** Read-only inventory ranks complete nonoverlapping path measurements, lists known gaps and explains restricted/shared storage. A true zero remains zero; incomplete batch readings are never promoted to measurements. Inspection-only sizes do not expand persistent growth history or cleanup authority. Passed 172 Swift and 105 scanner tests. Native AX fixture confirmed headings, size values, unknown path, no nested duplicate or deletion control, and a recoverable missing-location Finder action. No live personal folders opened.
7. [x] **Session history and restore.** Cleanup History keeps the last 50 local operation summaries, not an authorization list. Confirmed deletion, already absent, unfinished, restored and actual volume readings remain separate. Restore reviews list exact Trash/original pairs from a single recorded session. The engine preflights the entire group, pins directories without following links, then uses exclusive renames and reports any partial result. Tested collisions before and during restore, changed identities, missing parents, foreign receipts, persisted timestamp precision, and partial completion under temporary roots. All 179 Swift tests passed; the native fixture opened history, reviewed both pairs, cancelled, and kept both items. No user Trash entries restored.
8. [ ] **Distribution on another Mac.** Exercise the existing release runbook; actual notarization requires authorized Developer ID credentials and Apple submission, and first-launch acceptance needs a second Mac. Never substitute an ad-hoc signature for that evidence.

   Read-only preflight added and exercised: it reported both insufficient headroom (1.71 GiB vs 2 GiB required at the check) and no valid Developer ID Application identity. The Apple submission and independent Mac first launch remain unverified; no new share archive, installation or upload was attempted. The installed app's read-only scan found 0.43 GiB of regenerable candidates while an Xcode build was active; no real data was moved or deleted.

For each point: prove behavior with synthetic data, check affected accessible labels and controls, record results here and commit locally before implementing the next point. Leave the original icon, installed app, real user files and remote repo alone. If storage blocks verification, use Mac Cleanup for a measured proposal; moving files and permanently deleting them are separate approvals.
- [x] Document completed checkpoints, exact verification and remaining external requirements before handoff.

### First delivery: 2.9.0 (22)

Points 1–4 landed in order as `0468577`, `a28f0f7`, `8a9059b` and `6eba7cc`, each after its own fixture verification. The final sweep passed 107 core Swift tests, 41 app Swift Testing tests, 6 app XCTest tests and 104 scanner tests. All four native fixture flows passed from separate launches without operating on real cleanup data. Accessibility checks used the macOS AX interface, not spoken VoiceOver.

The local universal ZIP is `dist/share.wcfKGw/Mac-Cleanup-2.9.0-universal.zip`. Extracted signature, both architecture slices and their macOS 14.0 minimum, and the unchanged icon were checked. No installation, live cleanup or push. Points 5–7 remain planned. For point 8, the current keychain search found no usable Developer ID Application signing identity; notarization and an independent second-Mac first launch remain external gates.

### Local installation of the latest checkout

- [x] Built revision `6f98339` with the existing version metadata, 2.9.0 (22). Verified both architecture slices target macOS 14, the bundled scanner matches source, and the original icon is unchanged. The signed app is packaged in `dist/share.eebrBb/Mac-Cleanup-2.9.0-universal.zip`.
- [x] Quit the verified 2.7.0 (19) normally and atomically exchanged the bundles. The original app remains intact at `dist/install-latest.C2wAgq/Mac Cleanup.app`. Both signatures passed and both executables matched their pre-swap hashes.
- [x] Launched the latest build from `/Applications/Mac Cleanup.app` in a new process. The native accessibility tree exposed Cleanup History; saved cleanup preferences and staged Trash receipts had identical checksums before and after the upgrade. This was a local installation, not notarization or a cleanup.

### Refresh live results after cleanup

- [x] Reproduce stale results after Trash; cover partial permanent deletion and cancellation of the second confirmation.
- [x] Retire obsolete scan results and automatically run one read-only scan without retrying cleanup or interrupting a confirmation.
- [x] Verify the live list, retained selections, receipt and cancellation with isolated tests and native accessibility checks.
- [x] Document the verified behavior. All 180 Swift and 105 scanner tests passed. The isolated macOS Accessibility fixture confirmed that after a simulated move and receipt dismissal the original row was gone and the untouched row remained selectable. No user files were cleaned.

### Uninstall a Mac application

- [x] Extend the existing Applications inventory to include small standalone apps; keep every app out of ordinary cleanup, permanent deletion and bulk selection.
- [x] Add a single-app Uninstall review on macOS 14+: show the bundle, location, size, and what stays; Cancel/Escape leaves everything untouched. Block unsafe, changed, running, system and self bundles.
- [x] Verified scanner discovery, the Trash boundary, policy and identity rechecks, cancellation and refresh: 133 core Swift tests, 49 app Swift Testing tests, 6 app XCTest tests and 107 Python scanner tests passed. Both native Accessibility fixtures passed, including Cancel/confirm on a synthetic app. No real app was uninstalled. This verifies accessible controls, not spoken VoiceOver.
- [x] Documented the bundle-only scope and vendor-uninstaller cases in the README. Installed and launched the ad-hoc universal 2.10.0 (23); both slices target macOS 14. Verified incoming and previous signatures and hashes, unchanged preferences, staged receipts and original icon. The original 2.9.0 bundle is intact at `dist/install-2.10.0.XEQLJo/Mac Cleanup.app`; the new archive is `dist/share.nYVOzQ/Mac-Cleanup-2.10.0-universal.zip`. No push or notarization.

### Review optional leftovers when uninstalling

- [x] Discover identifiable app-specific caches, preferences and Application Support in the user Library; honor exclusions and refuse ambiguous or changed targets.
- [x] Add an initially unchecked, accessible checklist to the existing uninstall review with paths, sizes, and a warning for settings and saved work. Confirm only the reviewed subset; report partial moves accurately.
- [x] Verify bundle-only, cancellation/reopen, selected subset, and refusal/partial outcomes. All 140 core Swift tests, 50 app Swift Testing tests, 6 app XCTest tests and 107 scanner tests passed. Native Accessibility verified both bundle-only and selected-file flows with an in-memory app; filesystem safety tests used temporary trees and a substitute Trash destination.
- [x] Documented scope and exclusions in the README. Installed and launched local universal 2.11.0 (24); verified both signatures, both architecture slices (macOS 14), original icon, and unchanged preferences/staged receipts. Archive: `dist/share.8i6mag/Mac-Cleanup-2.11.0-universal.zip`. Preserved the previous 2.10.0 at `dist/install-2.11.0.6bPt06/Mac Cleanup.app`. No real app or Library item was uninstalled to test. No push or notarization.

### Below-1-GB notification and safe cleanup review

- [x] Observe real capacity and warn once per episode strictly below one decimal GB under the existing consent settings, independently of scheduled checks and early warnings.
- [x] Show a fresh, same-volume safe suggestion when available and route banner/default clicks to an exact recoverable review; no stale payload, auto-cleanup, or unrelated selection.
- [x] Verified threshold, retries, fresh/stale/missing suggestions, and unrelated manual selection: 145 core Swift tests, 54 app Swift Testing tests, 6 app XCTest tests and 107 scanner tests passed. From a real fixture notification, the named action reopened a closed window and Cancel left its item alone; a separate banner-body click permitted only the explicitly confirmed synthetic move. Accessibility verification used the macOS AX tree, not spoken VoiceOver.
- [x] Documented the notification, consent, threshold and Trash semantics. Installed and launched the ad-hoc universal 2.12.0 (25); both slices target macOS 14, and the original icon, saved preferences and staged receipts are unchanged. Previous app preserved at `dist/install-2.12.0.2LTfOb/Mac Cleanup.app`; archive `dist/share.jgPR69/Mac-Cleanup-2.12.0-universal.zip`. No actual disk pressure, cleanup, push or notarization.

### Delete checked safe items from a low-space alert

- [x] Let the user check individual safe suggestions and choose Trash or permanent deletion without changing sections.
- [x] Require a current plan and a complete set of new, verified Trash receipts; require explicit final confirmation and preserve unrelated Trash.
- [x] Verified empty, widened, stale and changed selections; partial, missing, reused and mismatched receipts; scoped cancellation and the Trash-only branch. All 207 Swift tests and 107 scanner tests passed. Five native Accessibility fixture runs covered initial Cancel, final Cancel in Overview, confirmed synthetic deletion, Trash-only subset and the original one-item alert route. No real files were cleaned, no real disk pressure was induced, and spoken VoiceOver was not tested.
- [x] Updated the README and architecture notes. Installed and launched universal 2.13.0 (26), checked both signatures and macOS 14 slices, and verified unchanged icon, preferences and staged receipts. Prior app: `dist/install-2.13.0.gCmAbJ/Mac Cleanup.app`; archive: `dist/share.2bwQE5/Mac-Cleanup-2.13.0-universal.zip`. Local ad-hoc build; no notarization or push.

### Editable cleanup reviews

- [x] Put native checkboxes, Select All/Deselect All and a live selection summary in Quick Cleanup and the shared cleanup review. Empty selections cannot proceed.
- [x] Only checked IDs reach execution; scope, simulator confirmation and receipt identities are revalidated. Refuse to move a checked folder containing an unchecked item. Unchecked final-confirmation receipts stay in Trash.
- [x] All 210 Swift tests and 107 scanner tests passed. Six distinct native Accessibility fixture flows passed: ordinary Quick Cleanup via the app menu, final-confirmation subset and cancel, planner, retry and post-move rescan. Also verified the planner cold-start check. Synthetic operations only; no spoken VoiceOver run or user-file cleanup.
- [x] Updated README and architecture notes. After the user closed their review, installed and launched the verified universal 2.13.1 (27). Preferences, staged receipts and icon unchanged. Archive: `dist/share.1EY0og/Mac-Cleanup-2.13.1-universal.zip`; previous app preserved at `dist/install-2.13.1.Zn6Rtv/Mac Cleanup.app`. No push or notarization.

### Share the 2.13.1 release as a disk image

- [x] Matched the archived app to the installed 2.13.1 (27) release. The release preflight found no valid Developer ID Application identity; no notarization or upload was attempted.
- [x] Packaged `dist/share.1EY0og/Mac-Cleanup-2.13.1-universal.dmg` with only Mac Cleanup.app and the Applications shortcut.
- [x] Verified the image checksum, mounted it read-only, checked the shortcut target and compared the entire app to the source. Verified the ad-hoc signature for both architectures (macOS 14+), then ejected the image. Size: 5,432,765 bytes. SHA-256: `6bae0f47addf89dfa6f61bee9f80f0ad888936cdcf998b9edbbea62fa1f8ad8b`. This local verification does not establish Gatekeeper acceptance on another Mac.

### Open the project to testers and contributors

- [x] Inspected reachable Git history and the release image. No recognizable credentials or exported user data were found. Existing commit metadata is retained unless the owner requests a different publication strategy.
- [x] Added entry points for installation and contributions; packaged and verified the upstream MIT notice with the universal app.
- [ ] Verify the developer prerelease image, publish it on GitHub, and confirm public access to source and release.
- [x] Documented a scan/review/cancel smoke test, privacy-conscious bug reports, fixture testing and the fork/PR workflow; 210 Swift and 107 Python tests passed.
