# Current task — 2026-12-11

Codex Pace 2.18.3 adds allowance dial needles, dated week ticks, and
three-decimal Week left readings at zero usage remaining. The window shares
the credit dashboard's adaptive spacing. Native fixture renders fit at
932 × 500, 932 × 524, and 1845 × 1039 points.

This checkout retains the renders and release test logs under
`.build/allowance-render` (about 2 MB) and the verified previous signed
app at `.build/Codex Pace rollback 2.18.2.app` (7.5 MB).

# Previous task — 2026-12-10

Codex Pace 2.18.2 hides the API credits row and Upcoming Dates marker at
$0.00. The toolbar still opens the balance editor.

All 159 release-mode Swift tests and eight Python tests passed. Native macOS
previews cover both zero and positive balances. The project-owned `.build`
retains the two `api-credit-visibility-*.png` previews and release test log
(about 0.4 MB) and the signed `Codex Pace rollback 2.18.1.app` (7.5 MB).

# Previous task — 2026-12-10

Codex Pace 2.18.1 plots credit bars at the actual balance reading times. A
polling gap has one bar spanning the elapsed time with the total observed
credit drop.

All 159 release-mode Swift tests and eight Python tests passed. Standard and
double-size previews and test evidence are retained under `.build/credit-poll-gap-*`
(about 0.32 MB together). The previous signed app is retained for this Mac at
`.build/Codex Pace rollback 2.18.0.app` (7.5 MB).

# Previous task — 2026-12-09

Codex Pace 2.18.0 adds Allowance Gauges after Credit Consumption in the
display cycle. The step chart uses current-window session logs and recent app
refreshes and ends at the latest refresh. A standalone zero or dash in a
credit gauge centers on the needle hub.

The local release build, 158 Swift tests, and eight Python tests passed.
Native tests cover click-through and alignment of both standalone values.
Native preview PNGs and
verification logs under `.build/allowance-2.18.0-*` are Codex Pace evidence
from this task (about 0.6 MB). Build outputs reuse the project's SwiftPM cache.
The previous signed app is retained locally at
`.build/Codex Pace rollback 2.17.4.app` for recovery.

# Previous task — 2026-12-09

Codex Pace 2.17.4 keeps the newest 15-second credit count visible below the
chart. Hovering shows the slot under the pointer, including zero usage and
missing measurements. Leaving the chart restores the newest count.

Native 1× and 2× previews with synthetic readings are retained in the existing
`.build` directory as `credit-readout-*.png`. Release test logs use the prefix
`credit-readout-2.17.4-`. The previous signed bundle is available for rollback at
`.build/Codex Pace rollback 2.17.3.app` (7.3 MB).

# Previous task — 2026-12-09

Codex Pace 2.17.3 distributes spare main-window height around the credit chart
and between the summary rows. The native regression test uses 932 × 524 points
as the reference and checks even row spacing and fit at 524 and 500 points,
with scrolling at 440 points.

All 156 Swift tests and eight Python tests passed. The Swift release test log
is retained in `.build/credit-window-2.17.3-swift-test.log`.

# Previous task — 2026-12-09

Codex Pace 2.17.2 reduces the vertical gaps around the credit-consumption chart
and between the summary rows. A native 2× preview with synthetic readings
showed all four rows without a scrollbar, and a regression test verified that
the layout fits in a 932 × 500 point window.

All 156 Swift tests and eight Python tests passed. The Swift release test log
is retained in `.build/credit-window-2.17.2-swift-test.log`.

# Previous task — 2026-12-09

Codex Pace 2.17.1 preserves recent credit measurements across anomalous polls
and tightens the spacing around the credit chart's time labels.

Pace's credit and weekly-usage histories both restarted at 2:25:18 PM ET.
Codex session observations showed continued spending in the same weekly
window. The original Pace poll was unavailable. A transient account or
weekly-window discrepancy best fits the simultaneous restarts.

Credit history now survives isolated invalid readings and waits for a second
matching poll before accepting an account or reset change. Confirmed balance
increases restart the pace estimate while earlier chart bars age out normally.
The 40-slot chart uses a two-point gap above its ten-point label row at standard size.

155 Swift tests and eight Python tests passed. Native standard and double-size
previews verified the tighter labels. The existing project-owned `.build`
directory retains `credit-label-spacing-*.png` and
`credit-history-resilience-*.log` (about 596 KB).
Release logs use `.build/credit-history-2.17.1-*.log`. The project keeps the
previous signed bundle as `.build/Codex Pace rollback 2.17.0.app` (about 7 MB).

# Previous task — 2026-12-08

Codex Pace 2.17.0 displays the 15s gauge in credits per minute and leaves
unavailable runway estimates blank. Hovering over a chart slot highlights it
and shows its measured credit use below the bars. The rolling 10m gauge's
help includes the total across the measured slots.

All 152 Swift tests and eight Python tests passed. Native 1× and 2× fixtures
verified the rate conversion, blank runway, and hover behavior for spend,
zero usage, and missing readings. The project-owned `.build` directory
retains the `credit-hover-2.17.0-*` previews, harness, and logs (about 1.8 MB).

# Previous task — 2026-12-08

Codex Pace 2.16.0 adds the 15s gauge before the 1m and 10m gauges. It uses
the credit chart's latest measured slot and observed peak. Week left shows
three decimal places in the credit card. The chart header is removed and
the two time labels use 55% of their previous font size.

All 152 Swift tests and eight Python tests passed. Native standard and double
previews verified the gauge order, chart labels and percentage precision.
The non-credit preview verified the existing percentage precision.
The project-owned .build directory retains the credit-collection-2.16.0
previews and test logs (about 376 KB).

# Previous task — 2026-12-08

Codex Pace 2.15.1 centers the primary pace, change, and runway as one group
within each gauge card. All 152 Swift tests and eight Python tests passed.
Native 1× light and 2× dark previews verified the placement. The existing
`.build` directory retains the two `credit-centering-2.15.1-*.png` previews
and the Swift and Python logs (about 308 KB).

# Previous task — 2026-12-08

Codex Pace 2.15.0 is verified locally. Both primary credit readings are
centered beneath their dials. Their change indicators and orange runway
estimates appear to the right. Each estimate uses its own pace. A white glyph
outline appears when a needle crosses a window label.

Detected credit spending opens the 40-slot credit chart. The newest
15-second measurement is on the right. Upcoming Dates advances to the
credit chart, which advances to Bars.

All 152 Swift tests and eight Python tests passed. Native 1× light and 2× dark
previews verified centering, both change directions, both runway projections,
and a crossing and non-crossing needle. The task reused the project’s
`.build` directory for the two `credit-consumption-*.png` previews and the
focused, suite, and Python logs (about 312 KB of retained evidence).

# Previous task — 2026-12-08

Codex Pace 2.14.0 is verified locally. The four-column credit row aligns its numeric readings below two compact dials and two time labels. The 10m and 1m watermarks identify the credit measures. Both peaks use the latest ten minutes of recorded gauge readings. Time remaining and runway use numeric cards.

All 150 Swift tests passed. After final dial geometry adjustments the native chart-switching test passed again. Standard and double-size fixture previews are in the project-owned `.build/credit-dial-standard.png` and `.build/credit-dial-double.png`.

# Previous task — 2026-12-08

Codex Pace 2.13.0 displays the rolling credit rate per minute and the balance drops recorded in the latest 60 seconds. Both credit alert snoozes survive relaunch and rearm on confirmed spending after expiry.

All 150 Swift tests and eight Python tests passed. The project-owned `.build/credit-minute*` previews and logs retain the native standard, double-size and alert renders and test evidence (416 KB).

## Previous task — 2026-12-05

## History and final planned idle

History shades the final idle block, marks runout and the weekly reset on the same calendar axis, and distinguishes an earlier banked reset expiry. The chart and countdown use the same recent-rate projection. Runout appears only when the allowance would be exhausted before the block begins.

Local verification passed 150 Swift tests, eight Python tests and the version sync check. Standard and double-size native previews used isolated sample readings. A third preview covered an earlier banked expiry. The existing project-owned `.build/final-idle-*.png` and `.build/final-idle-*.log` retain the previews and test results (about 560 KB).

Codex Pace 2.11.3 shows the gap from the History even-pace line on the first fresh weekly reading. With 99% usage left after 14 minutes it shows 0.9 pt below pace. At 15 minutes of readings the badge switches to recent-rate guidance.

All 149 Swift tests and eight Python tests passed. Standard and double-size native previews verified the header. The existing project-owned `.build` holds `weekly-position-standard.png`, `weekly-position-double.png`, `weekly-position-focused.log` and `weekly-position-suite.log` (308 KB of local verification evidence).

## Previous task — 2026-12-04

Codex Pace 2.11.2 is verified locally. After ten minutes of observed flat balance, the next spend starts a fresh average at the previous reading. Shorter pauses count normally. Credits last shows “early” while the estimate uses one observed drop.

All 148 Swift tests and eight Python tests passed. Standard and double-size native previews verified the early label. The existing project-owned `.build` holds `idle-credit-early-standard.png`, `idle-credit-early-double.png` and `idle-credit-suite.log` (372 KB of retained verification evidence).

## Previous task — 2026-12-04

Codex Pace 2.11.1 shows credit estimates immediately and uses up to ten minutes of locally retained balance readings. Both estimates report their measured span and reading count on hover. Credits last omits seconds for estimates of one hour or more. During credit spending the menu bar displays the remaining balance.

All 147 Swift tests and eight Python tests passed. A temporary native menu-bar fixture verified the credit balance using the application’s MenuBarExtra scene. Standard and double-size native renders verified the countdown. The project-owned `.build/rolling-credit-*.png`, `.build/rolling-credit-*.log` and `.build/credit-menu-focused.log` hold about 372 KB of local verification evidence.

## Previous task — 2026-12-04

Codex Pace 2.11.0 opens Upcoming Dates when recent readings first confirm Codex credit spending. The header shows credits per second and a countdown to balance exhaustion using up to five minutes of same-account, same-window readings. Manual chart selection continues to work during spending.

All 144 Swift tests and eight Python tests passed. A native panel test exercised automatic switching, manual cycling and renewed spending. Standard and double-size native previews used synthetic balances. The project-owned `.build/credit-spending-standard.png`, `.build/credit-spending-double.png` and `.build/credit-spending-suite.log` retain the visual and test evidence (about 420 KB). Verified locally.

## Previous task — 2026-12-04

Codex Pace 2.10.1 uses the system percent sign’s upper ring and slash with a proportionally scaled lowercase h in the History rate labels and Recent hover. Native previews verified the labels at both display sizes. All 142 Swift tests and eight Python tests passed. The project-owned `.build` directory holds the glyph previews and release test logs.

## Previous task — 2026-12-04

Codex Pace 2.10.0 moves the Run out at and Stop until rows into hoverable projections in History and hides those two rows in Upcoming Dates. Bars and Timeline retain their rows. Recent rounds in the History legend and shows the detailed rate on hover.

Native macOS previews with isolated readings verified all four views, each projection hover, the combined hover on the current dot, the precise-rate hover, and click-through to Upcoming Dates. The existing project-owned `.build` holds the native verification harness, preview images (`projection-*.png`, about 1 MB), and test logs. All 142 Swift tests and eight Python tests passed.

## Previous task — 2026-12-03

Codex Pace 2.9.1 fixes Return in the API credits editor. The first submission
saves the full amount shown in the field. Native editor tests with isolated
preferences cover the final cent, a final digit that makes an amount valid,
and rejection of a third decimal place. All 139 Swift tests and eight Python
packaging and updater tests passed.

## Previous task — 2026-12-03

Codex Pace 2.9.0 implements iCloud key-value sync of manual API credits and
reminder times, manual reset, planned idle time, and Codex credit expiration.
Existing conflicting values remain available for a choice in the app. Offline
updates, clears, sleep across a reset, relaunch, late deliveries, and account
changes were exercised with independent synthetic stores.

All 138 Swift tests and eight Python packaging/updater tests passed. Native
rendering verified both values in the conflict sheet. Project-owned evidence
in the existing `.build` directory includes `settings-sync-suite.log`,
`settings-sync-packaging-tests.log`, `settings-sync-release-build.log` and
`settings-sync-choice.png`. The reusable release bundle is in the existing
`dist/Codex Pace.app`.

The local 2.9.0 release build passed strict signature verification in local-only
mode. No eligible iCloud provisioning profile was found on this Mac. A profile
authorizing the app's key-value store, followed by actual two-Mac delivery,
is still needed to qualify live sync. Installed Pace is 2.8.0. The changes are
local to the checkout based on 25b1cd2.

## Previous task — 2026-12-03

Codex Pace 2.8.0 adds local USD API balance entry, an editable expiration marker,
and once-per-24-hour stale balance reminders in the final seven calendar days.
History now measures the 100% label before positioning its Y axis.

The native preview verified toolbar entry, saving a synthetic balance, reopening
it from its timeline marker, and confirming it unchanged. The preview bundle
was temporary and removed at exit. Native standard and double-size History
renders showed the full 100% label. All 130 Swift tests passed, including
reminder boundaries, receipts across relaunches, and date-only edits.
The existing project-owned `.build` contains the test log
`api-credit-and-history-tests-final.log` and the rendered `api-credit-dates.png`,
`history-axis-standard.png` and `history-axis-double.png` for review.
This is a local change based on 762eb69.

## Previous task — 2026-12-03

Codex Pace 2.7.0 implements four-state pace guidance locally. The screenshot
fixture renders “19.5 pt / catching up” at 74% usage left, 93.5% week left,
0%/h recent usage, and a remaining budget of 0.471%/h. The 2× native History
preview confirmed the badge and alignment. All 127 Swift tests passed, including
threshold boundaries, relaunch during the 10-minute hold, and interrupted observations.
The full test log is in the existing `.build/four-state-tests.log`.

## Previous task — 2026-12-02

Codex Pace 2.6.5 shows the recent usage and remaining hourly rates in the
History legend. Native 1× and 2× previews showed 14.3%/h and 4.46%/h on
one line. A measuring-pace preview showed the chart keys alone. The previews
and full 123-test passing log are in the existing `.build/history-hourly-rates*` files.

## Previous task — 2026-12-02

Codex Pace 2.6.4 uses the first chart click to focus the window. In a native
preview on macOS 27.2.1, a mouse click from another active app focused the
preview and preserved each of the four chart modes. The next click advanced
exactly once in each mode. The check used the existing `.build/check-chart-focus.swift`
with a temporary preview bundle and isolated history. All 123 Swift tests
passed (`.build/chart-focus-tests.log`).

## Previous task — 2026-12-02

Codex Pace 2.6.3 shows “Recent usage rate” and “Remaining rate” in %/hour.
Verified the help text in the native preview. All 123 tests passed, including
the 59- and 60-minute cases. The test log is in
`.build/recent-rate-tooltip-tests.log`.

## Previous task — 2026-12-02

Codex Pace 2.6.2 shortens the pace tooltip. The native preview’s accessibility
help showed “Last hour usage: 15.2%” and “Remaining rate: 3.73%/hour”.
All 123 tests passed. The test log is in the existing
`.build/compact-tooltip-tests.log`.

## Previous task — 2026-12-02

Codex Pace 2.6.1 explains the slowdown percentage on hover. The native preview
reported the expected help on the 69% metric with 24% remaining, 5h 23m of
active time, 14.3 percentage points used per hour, and a 4.46-point hourly
budget. Verified through macOS accessibility. The hover pop-up was not
visually confirmed. All 123 Swift tests passed. The full test log is in
`.build/slowdown-tooltip-tests.log`.

## Previous task — 2026-12-02

Codex Pace 2.6.0 uses up to an hour of recent readings to show the reduction
in hourly usage needed to reach the pacing deadline. Run out at uses the
same rate. The regression uses 56% remaining, 5.1% until the estimated reset,
and 46.2% even pace to verify 28% slowdown at a burn rate of nine percentage
points per hour. Native 1× and 2× previews are in the existing `.build`
directory under `recent-pace-*`.

## Previous task — 2026-12-02

Codex Pace 2.5.6 shows the live even-pace percentage in the History legend
and labels earlier windows “Previous.” All 123 Swift tests passed. The
standard-size preview showed the legend on one line with 74% usage left
and 59.9% even pace. The preview and test log are in the existing `.build`
directory under `history-legend-*`.

## Previous task — 2026-12-01

Codex Pace 2.5.5 shows the reported window opening through the next reported
or estimated reset, with a live Now marker even at 0% usage remaining. The
projected weeks still start at that reset. The chart’s accessibility summary
includes the current week and the current time.

All 123 Swift tests passed. Native previews at 0% confirmed the reported reset
at 2× in dark mode and the shorter estimated period at 1× in light mode. Git
history records the revision for the in-app update.

Reused the existing `.build` directory. The two `upcoming-dates-now` previews
and test log are local verification evidence for this change (356 KB total).

## Previous task — 2026-12-01

Prepared 2.5.4 locally. History’s Even pace line runs from 100% at the
reported window start to 0% at the planned stopping time and stays at zero
during planned idle. The header uses active time divided by seven days.

All 121 Swift tests passed. The regression covers an early reset, two hours
of planned idle, the chart endpoints and midpoint, and the live readout with
an older usage sample. A native double-size preview showed 2.4% on the chart
and 1.4% in the header with the earlier gray readings visible.

The existing .build directory holds the history-planned-stop preview and
two test logs as local verification evidence (about 250 KB).

## Previous task — 2026-12-01

Prepared 2.5.3 locally. This checkout now selects an Apple Development
certificate for both terminal builds and in-app updates. Existing ad hoc
installations can transition. Subsequent in-app updates check the installed
app’s designated requirement before replacing it.

Debug and release builds had different code hashes and satisfied each other's
designated requirement. The updater staged a matching signed fixture and
rejected an ad hoc replacement for a certificate-signed installation.
All 121 Swift tests and five updater integration tests passed. The installed
copy is 2.5.1. Documents consent across live updates still needs user verification.

Storage: reused .build and dist. The three signing build/test logs in .build
are local verification evidence (36 KB). Scoped test directories were removed.

## Previous task — 2026-12-01

Prepared 2.5.2 locally. History and the header share the effective weekly
window, live clock, and percentage formatter. The dashed line begins at
the current window opening and uses the full-week denominator throughout.
Usage observations retain their original times.

All 121 Swift tests passed. A regression covers an early reset with an older
usage sample and checks that the History readout matches the live header.
A native preview verified identical percentages and visible gray history.
The history-week-scale preview and test logs in the existing .build directory
are retained as local evidence (about 120 KB).

## Previous task — 2026-12-01

Prepared 2.5.1 locally. Upcoming Dates now shows the projected windows directly
under the metrics whenever a reset anchor is available. The heading and checkbox
were removed. History now places 100% at the reported current window start
and 0% at the active estimated or reported reset. The line and its percentage
use the same interval, with earlier readings visible on the date axis.

A native preview and accessibility presses verified the layout,
the projected week numbers, and the return to Bars. A second native preview verified the History line, label, and gray readings.
All 121 Swift tests passed.

The preview PNG and two test logs named always-on-dates in the existing .build
directory are retained as local evidence, together with the history-anchor preview
and verification logs (about 120 KB for the latter set). The native interaction check used a
scoped temporary directory.

## Previous task — 2026-12-01

Prepared 2.5.0 locally. Upcoming Dates follows History in the existing chart
cycle. It shows the next reset and dated expirations with an independent,
initially enabled seven-day projection overlay. Projected windows start at
the reported reset or an earlier active estimate. An expiring banked reset
does not move the projection anchor.

All 120 Swift tests passed. Native accessibility presses verified the full
cycle and the overlay checkbox, including its selection on returning to the
view. Native previews covered standard light and double-size dark windows.
Version synchronization and whitespace checks passed.

Storage: reused .build for builds and tests. The upcoming-dates preview PNGs
and verification logs in .build are local evidence (about 392 KB). The native
interaction check used an isolated temporary session directory.

## Previous task — 2026-12-01

Prepared 2.4.0 locally. The existing comparison button cycles through Bars,
Timeline, History, and back to Bars. History reads active and archived Codex
session logs on demand and keeps an incremental in-memory index. The chart uses
the existing pacing target and displays gaps between observed readings.

All 118 Swift tests passed. In an isolated native window, three accessibility
presses advanced through the complete cycle. Native previews covered 1× light
and 2× dark appearances. A read-only check against local session logs independently
confirmed the chart interval’s reading count and final value. Version synchronization and whitespace checks passed.

Storage: reused the project’s .build directory. The two history-2.4.0 preview
PNGs and history build/test logs there are local verification evidence (about
400 KB). The preview uses synthetic readings. Andrew confirmed the installed-app update from 2.3.0 to 2.4.0 worked.

## Previous task — 2026-11-30

Implemented the user-initiated source updater for 2.3.0. The installed app
can fast-forward a clean main in ~/Documents/codex-pace, build and verify a
replacement, and swap bundles before opening a fresh process. A failed launch
restores the previous bundle. The existing manual installer remains the first
installation path.

Validation: 116 Swift tests and four local Git fixture tests passed. The
native version popover rendered with the new action. Two independent launches
of a disposable macOS app verified the new-instance launch API. Bundle exchange
and launch-failure recovery were exercised with isolated fixtures. The local
2.3.0 release build passed signature verification. At validation time this
Mac was running the installed 2.2.3 build.

Storage: reused .build and dist. The update-relaunch logs and popover preview
in .build are local verification evidence (about 54 KB). Temporary Git, native
app, and bundle-swap fixtures were scoped to these checks and removed.

## Previous release — 2026-11-13
Prepared 2.2.3 to remove the inline Edit button from Planned idle. A native
2× synthetic preview showed the row without Edit and with aligned countdowns.
The moon button opened the editor in the isolated native window. All 113 tests
passed, including the existing row spacing checks.

Storage: reused .build and retained the task's planned-idle-2.2.3.png preview
and planned-idle-2.2.3-tests.log (about 300 KB total).

## Previous release — 2026-11-13

Prepared 2.2.2 to hide the Stop until row when its timestamp matches the
displayed Reset at row. The regression reproduced the duplicate before the
fix, and all 113 tests passed afterward. Native synthetic previews confirmed
the row is absent at 0% usage remaining and visible at 1% remaining.

Storage: reused .build and dist for local build outputs. Retained this task's
stop-until-2.2.2 test log and two preview PNGs in .build (about 151 KB total).

## Previous release — 2026-11-13

Prepared local 2.2.1 after confirming that the installed 2.2.0 suppressed a
credit alert using an earlier alert record for the current weekly window.
Live usage was exhausted and no snooze was active. Deduplication now applies
within a running instance; an explicit snooze still persists across launches.
All five focused alert tests passed, including the upgrade from the saved 2.2.0
marker and relaunch during a snooze. The local 2.2.1 app bundle passed signature
verification. The installed app is still 2.2.0.

Storage: reused the existing .build and dist directories. This task retained
.build/credit-alert-relaunch-2.2.1-build.log and refreshed dist/Codex Pace.app
and dist/bin/codex-pace as reusable local build outputs.

## Previous release — 2026-11-13

Prepared local 2.2.0 with a 30-minute snooze on the included-usage exhaustion
alert. Snooze is saved per account and survives relaunch. The next confirmed
credit decrease after expiry can show the alert again. OK and window close keep
the existing once-per-exhaustion behavior in 2.2.0.

Validation: all 112 tests passed, and a native synthetic preview confirmed the
alert layout. Version synchronization and git diff --check passed.

Storage: reused the existing /Users/andrew/Documents/codex-pace/.build cache.
This task retained credit-alert-snooze-2.2.0.png (40 KB) and
credit-alert-snooze-2.2.0-tests.log (about 24 KB) there as validation evidence.

## Previous task — 2026-11-12

Prepared 2.1.1 to prevent normal refresh metadata from erasing planned idle hours.
Removed exact deadline and pacing-target equality from idle-plan validity. Missing
account information and a temporary zero-length target preserve the saved plan.
Detected usage resets, completed weekly rollovers, and confirmed account switches
still clear it. Existing 2.1.0 persisted estimates decode without migration.

Validation: a one-second deadline correction reproduced unwanted clearing before
the fix; the regression now passes. All 111 tests pass (102 UI/model, 9 core),
including real-reset clearing, restored estimates, target changes, absent identity,
and weekly rollover. Three live reads with unchanged metadata preserved a sample
estimate in an isolated model; the user's exact live clearing event was not
reproduced. Native application inspection timed out, so no live UI verification
is claimed for this patch. Version synchronization and git diff --check passed.
Build/test artifacts reuse .build and dist; temporary diagnostic source and
process sample are under the chat's work directory. The temporary live diagnostic
test was removed before publication. Continue the authorized commit/push workflow;
Git history records the patch identity.

## Previous release — 2026-11-12

Prepared version 2.1.0 with manual planned-idle projections. Confirmed saved idle
hours clear when a usage reset is detected, including after relaunch. Also clear
an unsaved value in an open editor on reset, preventing Save from restoring the
previous window's hours. Updated the authoritative release version, derived
surfaces, README, and changelog. Commit and push to origin/main are authorized;
Git history records the publication identity.

Regression coverage includes reset notification without a saved estimate,
persisted clearing after relaunch, and existing pacing/persistence/target cases.
The slow-start test now gates the first response explicitly instead of assuming
that the native UI suite will schedule it within a fixed delay.

Validation: all 109 tests passed (100 UI/model and 9 core), including native
spacing and resize checks. Version synchronization and git diff --check passed.
Build outputs and test logs reuse the existing .build and dist directories.

## Previous local prototype — 2026-11-12

Implemented and installed local 2.0.15 with a planned-idle-hours editor in the
moon toolbar control. Manual remaining idle time adjusts the seven-day pace,
bars, menu percentage, extra pause and runout forecast; active time and idle
hours are visible separately. Actual usage and reset timestamps stay unchanged.
Fractional hours, presets, edit/clear, persistence, and automatic invalidation
on account/window/target/reset changes are supported. Runout assumes idle occurs
before exhaustion. Users reduce or clear remaining idle time after a break.

Validation: full suite passed (97 UI/model + 9 core tests). After a final
accessibility description correction and startup persistence guard, all six
focused idle tests passed, including a slow initial fetch spanning timer ticks.
Native preview verified save, clear, invalid-input blocking, and expected pace
changes. The original spacing and resize regressions were fixed by sizing the
new symbol within the existing toolbar. Release build, code signature, version
synchronization, and git diff --check passed. Installed 2.0.15 in /Applications,
restarted, and verified the new editor against the live usage reading. Editor
is open at zero idle hours for the user to choose. Git changes remain uncommitted
and unpushed, so the app correctly identifies itself as a development build.

Storage: reused the repository .build cache, logs, preview PNG and dist bundle.
A preview wrapper and prior installed 2.0.14 backup are under
/Users/andrew/Documents/Codex/2026-11-12/cod/work. Preview process was closed.

## Previous task — 2026-11-10

Prepared local 2.0.14: countdown numbers no longer use leading zeroes. Existing
18-point, right-aligned number cells, unit widths, and shared gaps remain intact,
so a single digit retains the space previously occupied by a two-digit number.
Updated the authoritative version, derived labels, changelog, and README.

Validation: all seven focused countdown/duration/column tests passed, including
native SwiftUI render sizing, hidden leading units, and preserved day/hour
columns. Native synthetic previews at 1× and 2× visually confirm unpadded
single-digit and zero values with aligned suffixes. Version synchronization and
git diff --check passed. Commit and push to origin/main authorized; Git history
records the publication identity. Installation has not been requested or
performed for this change; the running installed application remains unchanged.

Storage: reused /Users/andrew/Documents/codex-pace/.build as the existing build
cache (approximately 698 MB). Retained synthetic preview evidence in that directory as
countdown-no-zeroes-1x.png and countdown-no-zeroes-2x.png (approximately 376 KB combined),
owned by this task. No new directories, source copies, or worktrees created.

## Previous task — 2026-11-09

Fixed horizontal drift when repeatedly switching between 1× and 2×. Both
directions now retain the left edge, except for the existing onscreen adjustment
on expansion. Prepared local version 2.0.13 with synchronized release labels,
changelog, and README. Commit and push to `origin/main` authorized; installation
has not been requested or performed. Git history records the publication identity.

Validation: the new native-window regression failed before the fix and passed
afterward. All 10 targeted resize/placement tests passed, including repeated
cycles, right-edge starts, standard/full-size title bars, delayed measurements,
row changes, manual sizing, and screen clamping. Version synchronization and
`git diff --check` passed. Clicked repeated 1×/2× cycles in the isolated SwiftUI
preview and inspected both rendered sizes. Preview uses synthetic data with
polling disabled; its build revision is a fixture, not release provenance.
Preview processes were closed after checking. Installed-app verification remains
pending a separately authorized installation.

Storage owned by this task: reused `/Users/andrew/Documents/codex-pace/.build`
(approximately 783 MB total existing/reused build cache). Created
`/Users/andrew/Documents/codex-pace/.build/CodexPaceResizePreview.app`
(approximately 2.9 MB), a reusable local preview wrapper required for native UI
automation; generated output, not an installed application. No source snapshots,
dependency copies, or extra worktrees created.
