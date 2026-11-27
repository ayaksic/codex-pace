# Codex Pace

Codex Pace compares the percentage of Codex's seven-day usage allowance remaining
with the percentage of the current seven-day window remaining.

> Codex Pace is an independent, unofficial community project. It is not
> affiliated with, endorsed by, or sponsored by OpenAI. Codex and OpenAI are
> trademarks of their respective owners.

Codex Pace opens as a regular Dock app with one main window. The menu bar also
shows `usage / time`, so `82% / 83.0%` means 82% of usage and roughly 83% of
the week remain. The top row uses the same order. Click it for the exact values,
pace, and reset time. When the pace
says **Slow down**, the **Stop until** row shows how long it would take to get
back on pace if weekly usage stopped increasing, followed by the date and time
when usage could resume. The **Run out at** row beneath it shows when usage
would reach 0% if the average consumption rate since the window began continued
unchanged, as both a countdown and timestamp. At 0% usage remaining, the pace
label says **Stopped**. The **Stop until** row is hidden when its timestamp
matches the displayed **Reset at** row.

Countdowns keep seconds visible and reserve fixed-width number columns without
displaying leading zeroes. The next-update countdown appears in the toolbar;
its exact timestamp is available in its help text. Build details and the update
check open from the compact version and status icon in the toolbar. The status icon retains update status without a separate Latest label or information icon.

The projected runout calculation uses the fixed **Next update** timestamp as its
observation point. Its timestamp therefore stays put between refreshes while the
countdown ticks, then recalculates after the next usage reading. Refreshes happen
every 60 seconds at a displayed 2% or higher weekly usage remaining, and every
15 seconds at 1% or 0%. The next-update countdown uses the same interval.

While Codex Pace is running, a fresh reading of exactly 0% weekly allowance with an available banked reset sounds a one-time **Redeem now** alert and brings its window forward. This can fire on the first refresh after launch. Known accounts retain the alert history across relaunches. Redeem the reset manually in Codex.

Codex Pace shows a separate alert window when Codex explicitly reports that
included usage is unavailable, weekly usage remaining is 0%, and the usage-credit
balance decreases between fresh readings for the same account and weekly window.
By default, the alert appears once per exhaustion period while Codex Pace is
running. Relaunching lets the alert appear on a new confirmed credit decrease.
Choose **Snooze for 30 minutes** to close it and suppress this alert
for the same account. The snooze survives relaunches. After it expires, the
next confirmed credit decrease can show the alert again. Updates continue while
the alert is open or snoozed. A displayed 0% alone does not trigger it.
If Codex omits account identity, included-usage permission, or a valid balance,
Codex Pace cannot confirm credit consumption and does not alert. The balance is
the Codex usage-credit balance; this does not monitor separate API billing or
stop active Codex work.

Codex Pace also shows a separate alert when weekly usage changes from below 100%
to exactly 100% remaining. The alert stays visible until dismissed, and refreshes
continue while it is open. Repeated readings at 100% do not repeat the alert.
The last reading is saved separately for each known account so resets can be
detected across relaunches. A first reading at 100% without an earlier reading
does not trigger an alert. Reset estimates and countdowns alone do not trigger it.

Use the window button in the popover header to focus the main Codex Pace window.
The window shares the menu bar's live reading and refresh cycle. Closing it
leaves the app running; click its Dock icon to reopen the window.
Use the `2×` control in the main window to double the window and everything
inside it for viewing from farther away. The selection is remembered; use `1×`
to return to the standard size. Both presets keep the window's left edge fixed.
Near a display's right edge, expansion moves the window left to fit; subsequent
toggles retain that adjusted left edge without drifting horizontally. The menu-bar
popover stays compact. You can also drag the main window's edges or corners to
resize it with its content aspect ratio locked. Content scales with the width;
row changes grow or shrink the height while preserving your chosen width and
scale. The fitted content establishes the new aspect ratio for manual resizing.
Content scrolls vertically when it exceeds the available screen height.
The 1× and 2× presets fit the content at the selected scale. Scale-only layout
measurements preserve the chosen size without snapping back during a drag.
On launch, the window fits once after its first usage reading arrives, unless it
has already been manually resized while waiting.

Use the moon button to set **Planned idle time**: hours you still expect to spend
away from Codex before the current pacing target. Fractional hours are supported,
with 2h, 4h, and 8h shortcuts. **Active time left** subtracts those hours from the
remaining time; percentages keep the seven-day scale. The allowance and actual
reset timestamp do not change. Both bar views, menu-bar percentage, pace margin,
and extra pause guidance use the adjusted active time. When shown, **Run out at**
adds the idle hours to the existing average-rate projection, assuming all planned
idle time happens before exhaustion. This does not measure an active-use rate.

The main window shows the deducted idle time and remaining active hours. Use the
moon button to edit or clear the estimate. It is a manual estimate of
idle time **still ahead**: reduce or clear it after a break. It survives relaunches
through ordinary refreshes, deadline corrections, and pacing-target changes.
It clears on a detected usage reset, a completed weekly rollover, or a confirmed
account switch. Missing account information does not erase it. A detected usage reset also clears any unsaved idle
hours in an open editor. Input must be between zero and the remaining target
time; the deduction is capped as that deadline approaches.

Use the calendar-and-clock button in the header when a one-off usage reset is
expected before the timestamp reported by Codex. Codex Pace shows the manual
value as **Reset by (est.)**, remembers it across launches, and automatically
returns to the Codex-reported timestamp after the estimate passes or Codex
reports that the weekly usage allowance has reset to 100% remaining.
The **Time ahead** row is hidden while **Reset by (est.)** is visible.

Each available banked reset appears as a **Banked reset** row, with its expiration countdown and timestamp. When a known banked reset expires
before the natural reset, the main reset row becomes **Reset expires** and
counts down to that earlier deadline. Banked reset rows with that same expiration are omitted to avoid repeating it. Codex Pace preserves the server's
authoritative available count even when the server omits or caps detailed
expiration rows. The earliest of a banked-reset expiration, manual estimate, or
regular weekly reset drives the time percentage, both bar views, menu-bar value,
pace, and time-ahead values together. Stoppage time is hidden while the target is
a banked-reset expiration, since expiration does not replenish usage. It remains
available for weekly resets and manual estimates. Percentages retain the seven-day
scale: six days left is 85.7%. The time metric reads **To expiration** or **Early reset**
for an earlier deadline; the unlabeled timeline ends at that deadline; its help and accessibility description identify the target. **Reset at** is hidden while **Reset expires** is visible. When a credit is
used, expires, or becomes unavailable, pacing selects the next applicable target.
The expiration itself does not automatically apply a banked reset.

When the earliest known banked reset expires between the next two weekly
refreshes, the blue tile and menu bar show the current weekly balance. The purple tile
and menu bar show how much of the current week remains until its scheduled
refresh, excluding planned idle time. The paired bars use the same weekly scale.
The third tile shows usage left minus time left. During redemption planning, the label and color follow the same forecast shown below the bars. On track to redeem means projected zero precedes the weekly refresh. Speed up means projected zero falls at or after the refresh. Choose **Set a target to reach zero** to pace toward an earlier date and time. The label then tracks that target, and the summary shows the required hourly rate, its multiple of your usual rate, and how early or late you’re projected to finish. Click the target to edit or clear it. A confirmed zero balance shows Redeem now.
The scenario table compares half, usual, 1.5× and double the observed usage rate, and shows both how much earlier or later you’d reach zero than at your usual pace and how much time you’d have to redeem. When you set a personal target, the “Vs. target” column shows how early or late each scenario would reach zero. A delayed-start estimate gives the break-even rate for resuming at noon the day before the refresh. The resume cutoff shows when to restart if you pause and then return to your average rate. Restarting before this cutoff leaves time to redeem at zero. The summary also shows the current balance, estimated zero date, and time to redeem before the weekly refresh. The estimate uses the average consumption rate since the current week began and adds remaining planned idle time. Click the bars to switch between paired bars and a single plan timeline. A labeled line marks the weekly reset on the timeline, and the shaded section runs from that reset to expiration. Click the summary for the hourly target. After the weekly refresh, the main view resumes single-window
pacing toward the expiration using the refreshed balance. An active manual
reset estimate takes precedence over the combined plan.

During each available banked reset's final 12 hours, Codex Pace presents an hourly
warning at 12, 11, …, 1 hour remaining. A floating window comes forward with a sound
and an attention request, and remains until acknowledged. Acknowledgment does not
disable the next hourly warning. Simultaneous warnings share one window; hourly
history for known accounts survives relaunches. Warnings require Codex Pace to be
running and the Mac awake. After sleep or a refresh failure, warnings continue
from the last known expiration with availability explicitly labeled as last
confirmed until refreshed. Missed hours produce one current warning, not a
backlog. Unavailable, consumed, expired, or undated credits do not trigger
warnings. Using the reset remains a manual action in Codex.

Usage credits appear among banked resets in both windows, sorted by expiration
with the earliest date first and undated rows last, using the balance from the same
Codex refresh. A failed refresh labels the retained reading **Last known**;
missing or invalid balances show **Credits unavailable**, rather than zero.
Click the expiration date (or **Set expiration** when absent) to save a local `YYYY-MM-DD` calendar date or remove it. The manually entered expiration date is independent of the total:
credits can have different expirations. The countdown ends at **12:00 AM at the start of the selected date**, using this Mac’s time zone and daylight-saving rules. Passing the date shows a zero countdown and does not change the balance or remove the saved date. The visible balance uses whole credits at 1,000 or more and two decimals below 1,000; full source precision remains available in help text and is retained for alerts.
New installations have no manually entered expiration date.

## Build

```sh
./Scripts/build-app.sh
```

This creates:

- `dist/Codex Pace.app`
- `dist/bin/codex-pace`

Each app bundle is stamped with a build number derived from the Git commit count
and the exact source revision. The toolbar status control compares that revision with the public
repository's `main` branch on launch, every six hours, and whenever the control is clicked. Modified local builds are labeled as development builds instead of being
reported as current.

## Install

```sh
./Scripts/install.sh
```

The installer rebuilds and verifies the app, copies it to
`/Applications/Codex Pace.app`, installs the user LaunchAgent at
`~/Library/LaunchAgents/com.andrew.codex-pace.plist`, and launches the app. The
LaunchAgent opens Codex Pace at each graphical login without hiding its window.

Run the terminal report directly with:

```sh
dist/bin/codex-pace
dist/bin/codex-pace --json
```

You can also launch the built, uninstalled copy with
`open "dist/Codex Pace.app"`.

## How usage is read

Codex Pace starts the locally installed Codex app server and calls its read-only
`account/rateLimits/read` method. It uses Codex's existing login storage; Codex
Pace does not read, copy, or store authentication tokens.

The app-server protocol is experimental and can change with a ChatGPT/Codex
update. Codex Pace keeps all protocol-specific behavior in
`CodexRateLimitClient` and preserves the last successful reading if a refresh
fails.

Codex is normally found inside `/Applications/ChatGPT.app`. To use a different
binary, set `CODEX_PACE_CODEX_PATH` to its absolute path.

Official OpenAI documentation identifies the usage dashboard and `/status` in an
active Codex CLI session as the supported ways to view current usage:
<https://learn.chatgpt.com/docs/pricing#where-can-i-see-my-current-usage-limits>

## License

Codex Pace is available under the MIT License. See [LICENSE](LICENSE).

## Local fonts

The main interface uses the macOS system font; its three primary percentages use Seravek Medium when available, falling back to the system font. Existing alert and menu-bar typography can still use ABC Areal (Regular, Medium, Bold) when locally supplied. Copy
licensed `ABCAreal-Regular.ttf`, `ABCAreal-Medium.ttf`, and `ABCAreal-Bold.ttf` into
`Sources/CodexPaceUI/Resources/Fonts/` before building. Font binaries are ignored
by Git. They are registered only for the app process and carried into local app
bundles; no system font installation is performed. Builds without the font assets
fall back to the macOS system font. Distribution of builds containing the font
requires appropriate font rights.
