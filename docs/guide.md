# Codex Pace user guide

[Back to the README](../README.md) · [Timeline](#timeline) · [Resets](#resets) · [Credits](#credits) · [Local data](#local-data) · [iCloud sync](#icloud-sync) · [Signing and updates](#signing-and-updates)

## History

The three gauges show allowance left, time left and the difference between your balance and the pink target. At zero allowance, the third gauge counts down to reset.

**Active time left** uses a 168-hour week as its denominator. With seven 3½-hour breaks, a new week starts with 85.4167% active time left and a 100% allowance target. The clock pauses during quiet hours. The target also accounts for how much you usually spend during each active hour. That's why subtracting the two gauges can give a different answer from the third gauge.

History uses **All hours** until it has usage rates for at least two distinct clock hours outside quiet time. It then switches to **Adaptive** automatically. Click **Forecast** for details. Planned idle time applies in either mode. Overlapping breaks count only once.

### Reading the chart

History plots weekly allowance readings from Codex session logs as lines with breaks for gaps longer than 20 minutes. Short flat runs are smoothed for display only. History and consumption estimates ignore increases in remaining allowance within a weekly period, including stale readings from resumed sessions or other Macs. A new reset starts a fresh series even if the first reading is below 100%. Raw readings are retained.

The blue line shows the current period. The gray line overlays the previous observed period, aligned by elapsed time from each reported weekly start. Only the previous observed period is used, including when an early reset interrupted it. Ghost shows the prior balance at the same elapsed time when a reading matches or two equal readings bracket it within six hours. When no balance matches, the Ghost legend is hidden and the gray trace remains visible. The larger blue dot marks the latest app reading.

The pink **Target** starts at 100% and reaches zero at the pacing deadline minus planned idle time. The chart extends to the reported or estimated reset. Hover over a shaded quiet period to see its start and end in Eastern time.

The orange dashed projection ends at **Runout**. A projected surplus stays blue. The horizontal blue line shows what happens if you pause. Its pink ring marks when the target catches up to your balance.

Hover over the plot for the time, **Current**, **Ghost** and **Target**. A dash marks missing data. Hover over a projection for its timestamp and countdown, or the current blue dot for both.

### How Adaptive learns quiet hours

Adaptive uses up to 13 weeks of completed Eastern hours from the combined token workload, or this Mac’s workload when no peer is available. A date contributes only if it has recorded work. Each hour counts once per date, even after allowance exhaustion or when both Macs are active. Unrecorded work on an otherwise active date can look like inactivity.

For each weekday and clock hour, Pace requires five matching dates. Each full week of age halves the vote weight. The overall activity frequency from the past 14 days contributes two additional votes when it has five observations. Below 50% weighted activity an hour is quiet. Ties stay active. The longest continuous stretch wins, including across midnight, with a two-hour minimum and ten-hour cap. Each Eastern calendar date uses its own weekday’s mask. A fully observed pattern with no qualifying stretch keeps all hours active.

If your allowance drops twice during a learned quiet period, 10 to 30 minutes apart, Pace resumes active pacing at the second drop. This leaves the recurring schedule and planned idle time unchanged.

Patterns shows each weekday’s quiet window and activity date count. **Overall** means there was insufficient weekday evidence and the 14-day schedule applies. **Default** means neither estimate was available, or workload data was missing or partial. Adaptive then excludes 3:00–6:30 AM Eastern daily. Allowance readings still determine spending weights and rates. The clock countdown always reports actual active time.

### Budgets and forecasts

Adaptive compares each observed clock hour with the median rate across hours outside the overnight break. For a zero median it uses the mean. It bounds relative rates between 0.5 and 2, then blends them toward 1 with a history share of days / (days + 3), halved for partial-hour evidence. Unknown hours have weight 1. If all observed rates are zero, Adaptive spreads the allowance evenly across active hours. A partially active hour uses its own hourly profile. The heatmap and ghost retain the original observations.

The pink **Target** starts at 100% and spends in proportion to those weights. **1h budget** and the workload budgets divide the actual remaining allowance across future weighted time. With enough history, Adaptive forecasts immediately after reset using history alone. Recent stays blank until readings span 15 minutes. For the next forecast hour, the measured rate then gets 25% weight at 15 minutes of readings, rising continuously to 50% at 30 minutes and 75% at 45 minutes, where it stays. History supplies the rest of that hour and all later hours. Both rates are normalized for hour-of-day weights before applying the upcoming weights. Both lines pause during upcoming quiet periods. The chart, runout, projected balance and Patterns use the same forecast.

History estimates allowance spent per weighted hour over up to 13 weeks, including intervals with unchanged balances. It skips gaps longer than 12 hours, reset crossings, large refills and time after depletion. It prorates changes across quiet periods and requires 24 weighted hours and positive usage. With missing or partial history, Adaptive falls back to a positive recent rate. A zero recent rate then shows an unavailable forecast. Recent always reports measured usage. Choose **Forecast details** in the pacing menu to see which rates Pace used.

Hover over the forecast for expected spending and the projected balance. For example, a quiet period in the next six hours can lower the forecast even after a busy hour.

The dashed amber line in Adaptive History starts at your average rate over the last two hours. **Tapering from** shows that starting rate. As you work, Pace gradually blends it with your usual rate for each hour of the day. After two active hours, the starting rate has half the weight. After four, it has a quarter. Quiet hours pause both spending and tapering. If there’s too little history to estimate your usual rate, **Sustained pace** holds the starting rate constant during active hours.

The diamond marks the first of runout, your planned stop or the pacing deadline. The blue forecast, target, budgets and pause advice stay the same.

Pace decides when to show amber using the original steady rate. Both conditions must hold for ten minutes. A gap of up to 150 seconds between checks during those ten minutes is acceptable. The readings used for the one-hour and two-hour comparisons must still be within two minutes before their respective cutoffs. You must have used at least 9% of the weekly allowance over the trailing two hours, and holding that pace would leave at least 5 percentage points less than blue at the time the steady projection runs out or ends. The displayed curve can finish closer to blue because it tapers. For amber, a reset time correction of up to 60 seconds keeps the existing readings unless the allowance increases or the account changes. Pace uses this Mac’s recent account checks and hides the line when evidence is stale, coverage is insufficient or either condition lapses.

## Patterns

### Allowance

The Allowance heatmap shows median allowance spent per observed hour in Eastern time over the past 13 weeks. Hover for the sample count. Orange intensity reflects cost. Tildes flag preliminary results, dashes mean unknown and zero means measured zero. The high and low summary favors hours with at least three days of 45 minutes or more. These rates describe activity when observed and cannot predict whether you will work.

Local History reads 92 days of logs to cover 13 weeks and the first boundary. In hourly and three-hour estimates, observations from the latest five weeks receive twice the weight of older observations. Sample counts and coverage thresholds still use actual observations. The hourly estimate uses changes between nearby readings up to 20 minutes apart, splitting changes at clock boundaries in proportion to elapsed time. A one-point rebound does not count twice. Reset crossings, exhausted intervals and larger refills are excluded. Each local day contributes one rate per completed clock hour with at least 15 observed minutes. Three or more days with 45 minutes of coverage take priority. Otherwise shorter samples are included and the result is preliminary.

The top row compares expected use with your budget for the next six hours, or three if only one full block remains. Historical use summarizes matching past blocks. Each table row compares historical use for three hours against the budget for that block. Direct three-hour comparisons require readings within 15 minutes of each endpoint, gaps no longer than 45 minutes and no depletion, reset crossing, large rebound or unequal daylight-saving duration. With three matching days the median takes priority, favoring the same weekday when available. Otherwise Pace combines hourly medians weighted by time, using the minimum hourly day count. If any hour is unknown, one or two direct observations can still supply a preliminary estimate. A tilde marks preliminary rows. Differences larger than half a percentage point are highlighted.

### Quiet hours

**Patterns → Quiet hours** shows the weekly total and each weekday’s schedule in Eastern time. The total counts the scheduled hours in a typical seven-day week. In All hours mode, Pace explains when quiet hours become available.

### Workload

**Patterns → Workload** shows activity across available Macs even after the weekly allowance runs out. In Timeline, click **Workload** to the right of the toggle.

The heatmap counts distinct Eastern dates with recorded activity in each hour over the last 13 weeks. An hour with one update counts once, just like a busy hour. The daily list shows the 13-week combined window when peer data is present. Choose **This Mac** to see all locally retained dates. Hover over a row for token details. Token totals include cached input and count reasoning only once. Background runs can contribute. No observation means unknown.

Workload includes updates recorded after the weekly allowance runs out. The account credit change compares the first and last available balances in 13 weeks. It can include adjustments and other devices. Neither measure is converted into allowance points or used by Adaptive.

## Timeline

Click **History** to switch to **Timeline**. The layout menu on the left offers **One bar**, **Two bars** and **Dates**. Click **Timeline** to return to History. Switching back restores the selected layout.

Choose **One bar** or **Two bars** to compare usage and time. Both layouts use the recent rate for **Runout** and **Stop until**. Adaptive forecasting applies only to History.

Codex Pace measures up to an hour of its own readings in the current allowance
window. From the first fresh reading, the tooltip shows how many percentage points the remaining allowance sits above or below the History chart’s even-pace line. After 15 minutes of readings, it switches to rate-based guidance.
It keeps recent readings for the same identified account across relaunches.

- **Slow down** takes priority when recent usage exceeds the budget. The percentage is the reduction needed.
- **Catching up** means the rate is sustainable and the allowance is at least 3 percentage points below even pace.
- **Speed up** means the allowance is at least 3 points above even pace and recent usage is at least 10% below budget.
- **On pace** covers the other sustainable rates and shows 0% reduction.

Catching up and Speed up show a signed gap. For example, `-13.6%` means your remaining allowance is 13.6 percentage points below even pace. A change driven by the recent
rate needs 10 minutes of confirming readings. The first usable estimate, a change in weekly position
alone, or an edited pacing deadline can update the guidance immediately. The chart rates and runout projection
continue to use the latest reading.

**Runout** appears when that same recent rate would exhaust the allowance
before the pacing deadline. It shows a countdown and timestamp.
**Stop until** shows how long it would take to return to the seven-day pace if
weekly usage stopped increasing, followed by the date and time when usage could
resume. The row is hidden when the recent rate can last to the deadline or when
its timestamp matches **Reset**. At 0% usage remaining, the pace label says
**Stopped** until Pace detects Codex credit spending.

### Dates

Choose **Dates** as the third Timeline layout.

![Timeline with Dates selected, showing sample weekly resets, banked reset expirations and a credit expiration](dates.png)

Upcoming Dates shows the current week with a Now marker, even when the weekly
allowance is exhausted. The current week ends at the next estimated or reported
reset, where the projected 168-hour windows begin. The same date axis shows
available banked reset expirations and the saved credit expiration. A banked reset expiration is a deadline to use it.
Using it early can change the next reported reset and move the projected bands.
Click the API credit expiration marker to edit the saved balance.

## Resets

### Planned idle time

Use the moon button to set **Planned idle time**, the final hours you expect to spend
away from Codex immediately before the current pacing target. Fractional hours are supported,
with 2h, 4h, and 8h shortcuts. **Active time left** subtracts those hours from the
remaining time. Percentages keep the seven-day scale. The allowance and actual
reset timestamp do not change. Both bar views, menu-bar percentage, slowdown estimate,
pace margin, and extra pause guidance use the adjusted active time. **Runout**
projects from the latest reading at the recent rate. It appears only if the
allowance would run out before the final idle period begins. The recent rate measures usage over elapsed time,
including any breaks in the observation period.

The main window shows the deducted idle time and remaining active hours. Use the
moon button to edit or clear the estimate. The remaining idle time counts down once the final block begins. It survives relaunches
through ordinary refreshes, deadline corrections, and pacing-target changes.
It clears on a detected usage reset, a completed weekly rollover, or a confirmed
account switch. Missing account information does not erase it. A detected usage reset also clears any unsaved idle
hours in an open editor. Input must be between zero and the remaining target
time. The deduction is capped as that deadline approaches.

### Expected early reset

Use the calendar-and-clock button in the header when a one-off usage reset is
expected before the timestamp reported by Codex. Codex Pace shows the manual
value as **Reset by (est.)**, remembers it across launches, and automatically
returns to the Codex-reported timestamp after the estimate passes or Codex
reports that the weekly usage allowance has reset to 100% remaining.
The **Time ahead** row is hidden while **Reset by (est.)** is visible.

### Banked resets

Each available banked reset appears as a **Banked expiry** row, with its expiration countdown and timestamp. When a known banked reset expires
before the natural reset, the main reset row becomes **Reset expires** and
counts down to that earlier deadline. Banked expiry rows with that same expiration are omitted to avoid repeating it.

Codex Pace preserves the server's
authoritative available count even when the server omits or caps detailed
expiration rows. The earliest of a banked-reset expiration, manual estimate, or
regular weekly reset drives the time percentage, both bar views, menu-bar value,
slowdown estimate, and time-ahead values together. Stoppage time is hidden while the target is
a banked-reset expiration, since expiration does not replenish usage. It remains
available for weekly resets and manual estimates. Time percentages retain the seven-day
scale. Six days left is 85.7%. The time metric reads **To expiration** or **Early reset**
for an earlier deadline. The unlabeled timeline ends at that deadline. Its help and accessibility description identify the target. **Reset** is hidden while **Reset expires** is visible. When a credit is
used, expires, or becomes unavailable, pacing selects the next applicable target.
The expiration itself does not automatically apply a banked reset.

During each available banked reset's final 12 hours, Codex Pace presents an hourly
warning at 12, 11, …, 1 hour remaining. A floating window comes forward with a sound
and an attention request, and remains until acknowledged. Acknowledgment does not
disable the next hourly warning. Simultaneous warnings share one window. Hourly
history for known accounts survives relaunches. Warnings require Codex Pace to be
running and the Mac awake. After sleep or a refresh failure, warnings continue
from the last known expiration with availability explicitly labeled as last
confirmed until refreshed. Missed hours produce one current warning, not a
backlog. Unavailable, consumed, expired, or undated credits do not trigger
warnings. Using the reset remains a manual action in Codex.

### Reset alert

Codex Pace also shows a separate alert when weekly usage changes from below 100%
to exactly 100% remaining. The alert stays visible until dismissed, and refreshes
continue while it is open. Repeated readings at 100% do not repeat the alert.
The last reading is saved separately for each known account so resets can be
detected across relaunches. A first reading at 100% without an earlier reading
does not trigger an alert. Reset estimates and countdowns alone do not trigger it.

## Credits

During spending, choose **Credits** in the Timeline layout menu.

### Spending alert

Codex Pace shows a separate alert window when Codex explicitly reports that
included usage is unavailable, weekly usage remaining is 0%, and the usage-credit
balance decreases between fresh readings for the same account and weekly window.
By default, the alert appears once per exhaustion period while Codex Pace is
running. Relaunching lets the alert appear on a new confirmed credit decrease.

Choose **Snooze for 30 minutes** or **Snooze for 6 hours** to close it and suppress this alert
for the same account. The snooze survives relaunches. After it expires, the
next confirmed credit decrease can show the alert again. Updates continue while
the alert is open or snoozed. A displayed 0% alone does not trigger it.
If Codex omits account identity, included-usage permission, or a valid balance,
Codex Pace cannot confirm credit consumption and does not alert. The balance is
the Codex usage-credit balance. This does not monitor separate API billing or
stop active Codex work.

### Credit Consumption

When spending starts, Timeline switches to
**Credit Consumption**. History stays open. The menu bar shows the remaining Codex credit balance.
The 15s dial shows the latest collection period's pace in credits per minute.
The 1m dial shows credits used in the last recorded minute, and the 10m dial
shows the rolling credits-per-minute rate. Each dial shows the change from the
previous displayed value above the orange runway estimate at that dial's pace.
The fourth card shows time remaining in the usage window.

Each refresh averages the credits spent over the elapsed time observed, including
short pauses, up to a rolling ten minutes. After ten minutes of unchanged readings,
the next drop starts a fresh average at the last unchanged reading. The rolling
dial's tooltip shows the measured span, reading count, and chart total and marks estimates based
on a single observed balance drop as early. Recent readings carry across a
relaunch on this Mac for the same account and weekly window.
Runway is the time until the balance reaches zero at the corresponding pace.
It shows seconds below one hour and minutes for longer estimates. Unavailable
runway values are blank.

Credit Consumption shows the last ten minutes of balance readings, with the latest on the right.
Each bar spans the time between two readings. Hover to see the total credits and elapsed time.
An orange bar shows the combined balance drop across a polling gap.
When spending stops, an open Credit Consumption chart switches to History.

### Codex credit expiration

Usage credits appear among banked resets in both windows, sorted by expiration
with the earliest date first and undated rows last, using the balance from the same
Codex refresh. A failed refresh labels the retained reading **Last known**.
Missing or invalid balances show **Credits unavailable**, rather than zero.
Click the expiration date (or **Set expiration** when absent) to save a local `YYYY-MM-DD` calendar date or remove it. The manually entered expiration date is independent of the total:
credits can have different expirations. The countdown ends at **12:00 AM at the start of the selected date**, using this Mac’s time zone and daylight-saving rules. Passing the date shows a zero countdown and does not change the balance or remove the saved date. The visible balance uses whole credits at 1,000 or more and two decimals below 1,000; full source precision remains available in help text and is retained for alerts.
New installations have no manually entered expiration date.

### API credit reminders

Use the dollar-sign toolbar button to track API credits. Open **Credit grants** from the editor to check the balance, enter the amount in USD and optionally enter the expiration date. The API credit row shows the saved amount and opens the same editor. **Confirm unchanged** counts as a fresh check. Editing only the expiration date preserves the previous check time. The date is interpreted as midnight at the start of that day on this Mac.

During the final seven calendar days, Pace opens a reminder when the positive balance was last checked at least 24 hours ago. Reminders run while Pace is open and the Mac is awake, resume on wake or relaunch, and occur at most once per 24 hours. A zero balance, missing date, or passed expiration suppresses reminders.

## Window and refresh

Click the Dock icon or the window button in the menu bar popover to bring back the main window. The main window opens at 2× by default. Drag a corner to resize it. The popover stays compact.

Click the gold toolbar dial to refresh or hover for the next update time. Pace refreshes every minute at 2% allowance left or higher and every 15 seconds at 1% or 0%. Runout uses the timestamp of the latest reading, so the countdown ticks while the projected time stays put between readings.

## Local data

Codex Pace starts the locally installed Codex app server and calls its read-only
`account/rateLimits/read` method. It uses Codex's existing login storage. Codex
Pace does not read, copy, or store authentication tokens.

The app-server protocol is experimental and can change with a ChatGPT/Codex
update. Codex Pace keeps all protocol-specific behavior in
`CodexRateLimitClient` and preserves the last successful reading if a refresh
fails.

Pace looks for Codex in ChatGPT.app and Codex.app under `/Applications`. To select another binary, set `CODEX_PACE_CODEX_PATH` to its absolute path.

After the first successful account-identified refresh, Pace imports matching records from `sessions` and `archived_sessions` under `CODEX_HOME` (default `~/.codex`). It appends account readings on refresh and checks for new log data about once per minute while refreshing. The initial scan can take longer. Repeated cumulative counters within a session contribute once. Routine imports skip unknown owners. Workload shows a count only for local logs with unidentified token updates in the last 13 weeks. Older activity and recovered logs are excluded.

For a reviewed one-time workload backfill, run `codex-pace --recover-workload YYYY-MM-DDTHH:MM:SSZ` with the UTC end of the 13-week window. Preview first and check the counts. To approve that exact batch, repeat the command with `--apply FINGERPRINT` using the preview value. Use the same signed-in account, Mac, Codex home and timestamp. A changed batch needs a new preview.

Recovery considers unchanged, previously scanned logs ending without an owner, modified since the cutoff. It skips sessions already represented in workload data or linked to an explicit owner. At least one weekly reset must match the account to the second. Other observed resets on deduplicated updates must be within 60 seconds of a verified reset, with no competing account match. This is inferred ownership. Updates without reset data can follow a matched session. Review before approving, especially on shared Macs. Recovery writes workload rows and checkpoint receipts together. It leaves original logs, allowance and credit readings alone. Recovered workload participates in normal history sync.

Workload and balance data remain locally in `~/Library/Application Support/Codex Pace/workload.sqlite` indefinitely, even after source logs are removed. The database includes timestamps, hashed account and session identifiers, model, token counts, balances, allowance readings, resets and import positions. The database itself stays on this Mac and contains no message bodies.

Both readers stream plain JSONL and compressed `.jsonl.zst` rollouts. Compressed logs require the existing `zstd` executable in /opt/homebrew/bin, /usr/local/bin or /usr/bin on each Mac. If the decoder is missing or a compressed file is corrupt, the import is marked partial and history upload pauses. Changed archives replay from the beginning. Unchanged archives reuse their checkpoints. Duplicate sessions and cumulative counters are ignored across formats. After opening the updated app, allow the first scan to finish on each Mac before comparing synced activity.

Session logs lack account identity on individual allowance readings, so the History chart groups those readings by reset time. Gaps indicate missing observations.

## iCloud sync

### History across Macs

On Macs with iCloud settings sync enabled, run 3.2.0 or later under the same Apple and Codex accounts. **Patterns → Workload → All Macs** is the default. Until peer history arrives it shows local data. The source selector affects only Workload. The peer timestamp identifies the newest peer snapshot available on this Mac. Hover for the time Pace read it from the local iCloud cache. Apple controls delivery, so neither timestamp confirms receipt by the other Mac.

Each Mac publishes its own compressed 13-week snapshot through iCloud key-value storage at most once every ten minutes during refresh. It includes a hashed account identifier, pseudonymous session tags, hourly token counts, allowance and reset samples, daily opening and closing credit observations and recent account polls.

Messages, paths, model names and credentials are excluded. New snapshots replace older ones from that Mac. A Mac that stops reporting can leave its last snapshot in iCloud. Expired observations are ignored. Pace pauses uploads on an incomplete local import, account mismatch, excessive payload size or low quota. Settings keep reserved space.

Independent sessions add together. If the same session appears on two Macs in one hour, Pace keeps the summary with more updates. This avoids counting copied logs twice but can undercount disjoint fragments of a resumed session.

Shared allowance history keeps both ends of flat runs within ten-minute intervals and changes of balance or reset. Simultaneous readings contribute once. Account credit changes compare balance endpoints across devices. With peer data, History and Adaptive use the combined allowance timeline. Recent peer polls may extend a short recent window after wake. The current account reading always comes directly from Codex. Device refresh times and local pacing choices can still differ.

### Settings and conflicts

A sync-enabled build automatically shares four settings via the same Apple Account on both Macs. These are the API credit record, expected reset, planned idle time and Codex credit expiration. The last credit reminder time also travels. A confirmation on either Mac refreshes the balance check on both after delivery. Two disconnected Macs can both remind before they exchange updates.

Click the toolbar status icon to check sync availability. **Choose settings to sync** appears in the window and menu if both Macs already hold conflicting values. Select the value to use on both, or decide later. Independent edits merge, including clears made while offline. For concurrent edits to the same setting after setup, the later edit time wins, with a stable tie-breaker. Idle plans retain their original Codex account and week. Credentials and window preferences stay local.

### Signing profile

The app needs iCloud Drive available for account identification and a macOS signing profile authorizing the **Key-value storage** capability for `com.andrew.codex-pace`. Use the same team and store identifier on both Macs. For development profiles, include both Macs' provisioning device IDs if distributing one bundle. The build checks the configured signing certificate, profile expiry, device eligibility and entitlements. It picks a matching profile from Xcode's provisioning directories. To select a specific profile, set its path in the checkout.

```sh
git config --local codexpace.iCloudProfile "/path/to/Codex Pace.provisionprofile"
```

Without a matching profile, builds continue to support local settings and identify that mode in build details. An explicitly configured invalid profile fails the build. A change of Apple Account pauses sync. If edits were made under a different account, the build details popover lets you release them only after returning to the original account.

## Signing and updates

Each app bundle is stamped with a build number derived from the Git commit count
and the exact source revision. The toolbar status control compares that revision with the public
repository's `main` branch on launch, every six hours, and whenever the control is clicked. Modified local builds are labeled as development builds instead of being
reported as current.

When the installed app detects a different revision, open the build details popover and
choose **Update and Relaunch**. Pace fetches `origin/main` in
`~/Documents/codex-pace`, fast-forwards a clean `main`, and builds while the
current app stays open. It verifies the staged bundle before replacing the app
and opening the new version. If the build fails, the checkout can already be
current. Fix the build and retry from the popover.

### Keep Documents access across updates

Choose a signing certificate once in the checkout used by the updater. Run
`security find-identity -v -p codesigning` and copy the 40-character fingerprint
of your Apple Development identity. Save it in the checkout.

```sh
git config --local codexpace.signingIdentity YOUR_CERTIFICATE_FINGERPRINT
```

Terminal builds and **Update and Relaunch** both read this setting. A configured
certificate requires its private key in your keychain. Builds stop if signing
with that identity fails. An unconfigured checkout produces ad hoc builds.

macOS may ask for Documents access once more when the first certificate-signed
version uses the checkout. Later in-app updates must satisfy that version’s
signing requirement. If you renew the certificate, update the fingerprint here.

## Local fonts

The main interface uses the macOS system font. Its three primary percentages use Seravek Medium when available, falling back to the system font. Existing alert and menu-bar typography can still use ABC Areal (Regular, Medium, Bold) when locally supplied. Copy
licensed `ABCAreal-Regular.ttf`, `ABCAreal-Medium.ttf`, and `ABCAreal-Bold.ttf` into
`Sources/CodexPaceUI/Resources/Fonts/` before building. Font binaries are ignored
by Git. They are registered only for the app process and carried into local app
bundles. They are never installed system-wide. Builds without the font assets
fall back to the macOS system font. Distribution of builds containing the font
requires appropriate font rights.
