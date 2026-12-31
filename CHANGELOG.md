# Changelog

## 3.21.1 — 2026-12-31

- History now aligns both runout times on the right. When Pause appears, it sits between the legend and the first runout time.

## 3.21.0 — 2026-12-31

- Pace resumes active budgeting and forecasting early when your allowance drops twice 10 to 30 minutes apart during a learned quiet period. Future quiet periods and planned idle time stay unchanged.

## 3.20.3 — 2026-12-29

- Fixed a bug that could hide how long the current balance had held in History. The history filter now tolerates weekly reset time corrections of up to 60 seconds while still rejecting stale balances.

## 3.20.2 — 2026-12-29

- The third gauge now uses a linear scale from −25 to +25 percentage points. A gap of +0.4 points puts the needle 1.44° right of center.

## 3.20.1 — 2026-12-29

- The amber projection keeps its history when the reported weekly reset shifts by up to 60 seconds. A refill or account change still clears that history.
- The age beside the refresh dial appears in seconds only when the last successful reading is more than a minute old.

## 3.20.0 — 2026-12-29

- The main window opens at 2× and still resizes by dragging a corner. The View menu size toggle is gone. The menu bar popover stays compact.
- The amber projection now tolerates up to 150 seconds between checks during its ten-minute confirmation period. A missed refresh followed by a small delay no longer hides the line. The two-minute limit for historical readings is unchanged.

## 3.19.0 — 2026-12-29

- The refresh dial now shows how long ago usage last updated. If a refresh fails, History shows the age in amber above the chart and indicates when a retry is underway. Hover for details.
- When usage is stale, the Pace gauge shows a dash. The separate error row is gone, keeping the window size steady during a timeout and recovery.

## 3.18.0 — 2026-12-28

- The dashed amber line in Adaptive History now starts at your two-hour average and gradually returns to your usual hourly pattern. The starting rate’s influence halves every two active hours. Quiet hours pause both spending and tapering. With too little history, the line keeps its steady pace.
- The same rules decide when amber appears. Pace still checks the five-point gap against blue using the steady rate, so the tapered line can finish closer to blue. The blue forecast, budgets and pause advice are unchanged.

## 3.17.1 — 2026-12-28

- **Sustained pace** now uses the same compact percent-per-hour symbol as **Recent** in History, Forecast details and chart hover labels. The symbol fits the font at each display size. VoiceOver and text-only help spell out “per hour.”

## 3.17.0 — 2026-12-28

- Adaptive History adds a dashed amber **Sustained pace** line. It shows when you’d run out or how much you’d have left if your two-hour average continued through active hours. It respects quiet hours and planned idle time. The blue forecast, budgets and pause advice stay the same.
- The line appears when both conditions have held for 10 minutes. You’ve used at least 9% of your allowance in the past two hours, and the blue forecast shows at least 5 percentage points more remaining where the amber line ends.

## 3.16.5 — 2026-12-28

- Pace shows a short warning when a usage check returns an HTML error page. The app retries automatically and clears the warning when fresh usage arrives.

## 3.16.4 — 2026-12-28

- Ghost shows the nearest recorded percentage along continuous sections of the history line and stays hidden in gaps.

## 3.16.3 — 2026-12-27

- Ghost keeps showing the previous allowance period when the reset time shifts for several minutes during rollover.

## 3.16.2 — 2026-12-25

- The reset estimate picker only allows future minutes before the weekly reset. It adjusts if Codex reports a new deadline while the picker is open.

## 3.16.1 — 2026-12-24

- History and Timeline show the Codex credit balance and expiration only when the balance is positive. Upcoming Dates follows the same rule. Saved expiration dates and API credits are unchanged.

## 3.16.0 — 2026-12-23

- Pace opens the full Credits timeline when spending begins. It stays there through idle periods and relaunches until Pace detects a reset. You can still switch views manually.
- The fourth card on the Credits timeline shows your remaining Codex credits. Hover for the full balance.

## 3.15.0 — 2026-12-22

- Preview and recover older workload updates from sessions missing account IDs with `codex-pace --recover-workload`. Recovery checks weekly reset times and requires approval of the exact batch.
- Workload now counts only unidentified local logs with token activity in the last 13 weeks. The notice disappears when there are none.

## 3.14.0 — 2026-12-22

- Patterns now separates Allowance, Quiet hours and Workload. Compare expected use with the next six hours’ budget, see your weekly quiet-hour total and scan three-hour blocks by weekday.
- Workload dates now read “Wed, Aug 19.” Hover over a row for the full date and token details.

## 3.13.0 — 2026-12-22

- Forecast details now lead with estimated runout or projected balance. Compare your budget with expected use side by side, then scan quiet hours by weekday. Forecast calculations are unchanged.

## 3.12.1 — 2026-12-22

- Adaptive quiet hours respond faster to schedule changes. Each weekday’s activity now carries half as much weight for every week it ages.

## 3.12.0 — 2026-12-22

- History shows how long the current percentage has held since its first recorded reading this week.
- Quiet hours now include light activity below 25% of the median nonempty hour over the last 14 days. Pace counts fresh input and output tokens and excludes cached input.

## 3.11.0 — 2026-12-21

- History now switches from All hours to Adaptive automatically once it has usage rates for two distinct hours outside quiet time. The Forecast button opens details directly. Previous pacing selections no longer apply.

## 3.10.5 — 2026-12-21

- Reduce CPU use during refreshes by reusing completed local and synced history summaries. Recalculate affected periods when older activity arrives or the sync window moves.

## 3.10.4 — 2026-12-21

- Update the menu bar only when its text or accessibility label changes. Skip redundant clock updates in hidden windows while keeping background monitoring active.

## 3.10.3 — 2026-12-21

- Reduce dashboard CPU use by animating the refresh dial with Core Animation and skipping dashboard updates while hidden. Monitoring and menu bar updates continue in the background.

## 3.10.2 — 2026-12-20

- Keep the time gauge rolling smoothly in History and Timeline while the dashboard updates. Core Animation now moves the digits independently of dashboard layout.

## 3.10.1 — 2026-12-20

- Keep the center time gauge rolling to four decimal places across Timeline and History, including banked reset expirations, manual reset estimates and planned idle time.

## 3.10.0 — 2026-12-19

- Show an Adaptive forecast as soon as the allowance resets when enough history is available. Recent stays blank until readings span 15 minutes.
- Increase the weight of recent usage in the next forecast hour from 25% at 15 minutes to 75% at 45 minutes. Forecast details shows the current mix. Later hours use history alone.

## 3.9.1 — 2026-12-19

- Keep the previous week’s Ghost line visible when the reported reset time shifts by a few seconds during rollover.

## 3.9.0 — 2026-12-17

- Switch between History and Timeline with one centered button. Keep the selected pacing mode and Timeline layout when switching views.
- Choose One bar, Two bars or Dates from the Timeline layout menu. Credits appears fourth while spending credits.
- Open Workload beside Timeline and Forecast details from the History pacing menu. Use the status icon for build details in either view.
- Add screenshots and a worked pacing example to the README. Move detailed calculations, alerts and sync setup to the [user guide](docs/guide.md).

## 3.8.1 — 2026-12-17

- Size the build and update popover to fit its contents, including longer sync messages.
- Center Runout between the History legend and Pause, with or without Ghost. Shorten the hourly budget label to “1h budget”.

## 3.8.0 — 2026-12-17

- Ignore stale increases in Current, Ghost and historical consumption within each weekly period. Keep the raw readings and recognize resets even when the first new balance is below 100%.
- Show Current, Ghost and Target on chart hover. Hide the Ghost legend when there is no matching balance and keep the previous period’s line.
- Combine both Timeline layouts under One bar and Two bars. Remove the standalone Allowance view and return to History when credit spending ends.
- Place History between the pacing menu and Patterns. Keep header icons aligned across views.

## 3.7.0 — 2026-12-16

- Hover over a gray quiet-hours band in Adaptive History to see its start and end times in Eastern time, including half hours.

## 3.6.0 — 2026-12-14

- Simplify History pacing to Adaptive and All hours. Saved Active hours selections migrate to Adaptive, which retains the 3:00–6:30 AM Eastern fallback.

## 3.5.1 — 2026-12-13

- Recover compressed Codex session history in Workload and History, including archived sessions. Keep account checks and count repeated token counters only once.

## 3.5.0 — 2026-12-13

- Put Adaptive History first and open History by default even during credit spending. Center view controls and remove explanatory toolbar labels outside History.
- Learn separate Adaptive quiet hours for each weekday from up to 13 weeks of token activity across Macs, including work after allowance exhaustion. Show the seven schedules and fallbacks in Patterns. Keep allowance readings for spending rates and forecasts.

## 3.4.0 — 2026-12-13

- Explain expected allowance use and the projected balance when hovering over the History forecast row.
- Add minor History ticks at 25% and 75% and remove the approximation symbol from Ghost.
- Adaptive learns daily quiet hours from the last 14 days of allowance readings. Patterns and the pacing tooltip show the schedule. Active hours stays fixed at 3:00–6:30 AM Eastern.

## 3.3.1 — 2026-12-13

- Keep banked expiry and credit labels aligned with their countdowns in the compact History menu.

## 3.3.0 — 2026-12-13

- Show remaining active hours as a percentage of the full 168-hour week in both Active hours and Adaptive. The pink line and right gauge still use the selected pacing strategy.

## 3.2.1 — 2026-12-13

- Keep the 3:00–6:30 AM Eastern bands visible after each morning passes in History’s Active hours and Adaptive modes.

## 3.2.0 — 2026-12-13

- Extend Patterns and Adaptive to 13 weeks. Give the newest five weeks twice the weight without changing sample counts.
- Combine account-matched activity and allowance history across Macs via iCloud. Show the latest peer timestamp and let Workload switch between All Macs and This Mac.

## 3.1.0 — 2026-12-13

- Keep account-specific workload and balance history on this Mac. Show hourly coverage and daily activity in Patterns, including updates after allowance exhaustion. Adaptive forecasts remain separate.
- Smooth the current and previous History traces and preserve gaps over 20 minutes.

## 3.0.2 — 2026-12-12

- Show the full Even pace percentage in History and restore the rolling four-decimal countdown in Active hours.
- Remove “at” from timestamps and shorten the Runout and Reset labels.
- Adjust spacing in Timeline, Bars and Dates to fit more rows before scrolling. Leave full-screen window sizing to macOS.

## 3.0.1 — 2026-12-12

- Give the History chart more room by narrowing the countdown panel and moving the legend up beside Runout and Pause. Longer summaries use a second row when needed.

## 3.0.0 — 2026-12-12

- All three History views now show the forecast on the left and Pause on the right. The reset date stays with its countdown in the side panel, and the chart retains its reset marker.
- This milestone brings together Adaptive pacing, the previous period’s ghost, the expanded History chart and the sweeping refresh dial.

## 2.27.0 — 2026-12-12

- Move countdowns beneath the hourly budgets in every History mode and extend the plot to the bottom of the window.

## 2.26.0 — 2026-12-12

- Show seconds only in the final hour of countdown rows. Click the sweeping toolbar dial to refresh, and switch between 1× and 2× window sizes in the View menu.
- Switch views from the top menu. Clicking a chart or gauge leaves the current view in place.

## 2.25.0 — 2026-12-12

- Open History with Adaptive as the default, roll Target left to four decimal places and match the runout path and endpoint to the orange date.

## 2.24.0 — 2026-12-12

- Blend recent use with local history for the first hour of Adaptive forecasts, then use historical pace. Keep Recent and the allowance budgets unchanged.

## 2.23.2 — 2026-12-12

- Restore the percent sign on the pace gauge and the custom per-hour symbol beside the Recent value in History.

## 2.23.1 — 2026-12-12

- Scale the toolbar menus with the dashboard and give History larger dials beside their readings.

## 2.23.0 — 2026-12-12

- Add named view and pacing menus, compare runout with reset and show near-term budgets beside weekly history.
- Separate projected and historical usage in Patterns, add keyboard focus and clarify chart units, sample quality and expirations.

## 2.22.0 — 2026-12-12

- Add Adaptive to History. Weight the target, runout and workload budgets by local hourly usage, preserving quiet hours and the actual reset.

## 2.21.0 — 2026-12-12

- Add a 24-hour usage heatmap and preliminary workload estimates from shorter observations. Ignore one-point reporting fluctuations and leave missing hours unknown.

## 2.20.0 — 2026-12-12

- Overlay the preceding observed allowance period on the current week in History. Compare both balances at the same elapsed time.
- Add Usage patterns to the History toolbar with three-hour budget comparisons and a six-hour estimate based on local readings.
- Add a remembered All hours / Active hours switch to History. Active hours skips 3:00–6:30 AM Eastern daily in the pace line, gauges and projections.

## 2.19.2 — 2026-12-12

- Extend the History plot to the right edge, move the current percentage into the legend, lighten chart labels and give countdown rows more space.
- Show the full reset timestamp only once when the countdown already includes it.

## 2.19.1 — 2026-12-12

- Size History around the countdown rows so all three stay visible in full screen. Give the plot more room when event dates fit on one line.

## 2.19.0 — 2026-12-12

- Roll the Week left digits continuously in gauge views. Pause animation when the window is hidden and keep one-second updates with Reduce Motion.
- Run all three allowance gauges from red to green, with overspending pointing left.

## 2.18.7 — 2026-12-12

- Update the Week left gauge every second between usage refreshes.

## 2.18.6 — 2026-12-12

- Lead with the signed pace gap and show “Slow down” below it when allowance is behind. Make small gaps easier to see on the dial.
- Show four decimal places for Week left in gauge views.
- Skip Credit Consumption when spending is inactive and switch to Allowance Gauges if spending stops while the chart is open.

## 2.18.5 — 2026-12-11

- Match the 1m credit dial’s reading, peak, and change indicator to the precision of the 15s and 10m dials.

## 2.18.4 — 2026-12-11

- Replace the three usage cards with allowance dials and keep rate guidance available on hover.
- Match the credit dial gradient. Usage left runs from red to green, while time left and pace run from green to red. Stopped points to red.

## 2.18.3 — 2026-12-11

- Add needles to the allowance dials and show Week left to three decimal places when usage reaches zero.
- Use dated ticks on the weekly allowance chart, remove the Even pace legend, and fit the dashboard to the available window height.

## 2.18.2 — 2026-12-10

- Hide the API credits row and expiration marker when the balance is $0.00. Keep balance editing available from the toolbar.

## 2.18.1 — 2026-12-10

- Plot credit consumption using actual balance reading times so normal polling drift keeps the chart continuous.
- Show the total observed credit drop across a missed poll as one bar labeled with the elapsed time.

## 2.18.0 — 2026-12-09

- Add allowance gauges and a weekly step chart to the click-through display cycle.
- Center a standalone zero or dash beneath the needle hub in the credit gauges.

## 2.17.4 — 2026-12-09

- Keep the newest 15-second credit count visible below the credit chart. Hover over a slot to see its count, then move off the chart to return to the newest reading.

## 2.17.3 — 2026-12-09

- In the main window, the gaps around the credit-consumption chart and between summary rows expand to fill the available height. Shorter windows tighten those gaps before scrolling.

## 2.17.2 — 2026-12-09

- Tighten the gaps above and below the credit-consumption chart and between the summary rows so the four-row layout fits without scrolling at double size.

## 2.17.1 — 2026-12-09

- Preserve recent credit measurements when a poll reports an anomalous balance or account state.
- Reduce the vertical spacing around the 40-slot chart's time labels.

## 2.17.0 — 2026-12-08

- Show the 15s gauge in credits per minute and leave unavailable runway estimates blank.
- Hover over a bar to see credits used in that 15-second slot. The 10m gauge tooltip shows the chart's total.

## 2.16.0 — 2026-12-08

- Credit consumption opens with a 15s gauge for the latest collection period, with its observed peak, change, and projected runway.
- Week left shows three decimal places in the credit-consumption cards. The chart drops its header and shrinks its time labels.

## 2.15.1 — 2026-12-08

- Center the pace, change, and runway together within each credit gauge card.

## 2.15.0 — 2026-12-08

- The credit dials keep the pace centered under each gauge and show its change and projected credit runway to the right. The orange runway uses each dial's own pace. A window label gains a white outline when the needle crosses its lettering.
- Detected credit spending opens a ten-minute chart with 40 fifteen-second slots. The newest measured balance drop appears at the right. Click through from Upcoming Dates to open the chart manually.

## 2.14.2 — 2026-12-08

- Center the content vertically in the four credit-consumption cards.

## 2.14.1 — 2026-12-08

- The 1m credit gauge comes first, followed by the 10m rate. Each arc runs from green at zero to red at its observed peak. Peak labels have enough room below their digits at both display sizes.

## 2.14.0 — 2026-12-08

- The credit-spending view has four cards. The first two show credits per minute and credits used in the last recorded minute as numeric readings with dials scaled to their individual ten-minute peaks.

## 2.13.0 — 2026-12-08

- The credit rate shows credits per minute. Its pill shows credits spent in balance drops recorded over the latest minute.
- The credit-consumption alert can be snoozed for 30 minutes or 6 hours.

## 2.12.0 — 2026-12-05

- History shades the final planned idle period and marks runout and reset on the date axis. The runout forecast uses the recent rate through the start of that period.

## 2.11.4 — 2026-12-05

- The pace badge shows a signed percentage for the gap from even pace, such as `-13.6%` below pace or `+13.6%` above it.

## 2.11.3 — 2026-12-05

- The pace badge shows the gap above or below even pace from the first fresh weekly reading. After 15 minutes of readings, it switches to recent-rate guidance.

## 2.11.2 — 2026-12-04

- After ten minutes of unchanged Codex credit readings, the next balance drop starts a fresh pace average. Credits last marks estimates based on one observed drop as early.

## 2.11.1 — 2026-12-04

- Credits per second and Credits last use available balance readings immediately and smooth over a rolling ten minutes. Hover over either to see the measured span and reading count. Recent readings survive a relaunch.
- The menu bar shows the remaining Codex credit balance during spending. Credits last shows seconds for estimates under one hour.

## 2.11.0 — 2026-12-04

- Detected Codex credit spending opens Upcoming Dates and shows the recent credits per second and estimated time until the balance reaches zero.

## 2.10.1 — 2026-12-04

- History uses a compact percent-per-hour glyph for Recent, Remaining, and the precise Recent rate on hover. A small lowercase h replaces the lower ring of the percent sign.

## 2.10.0 — 2026-12-04

- History plots Run out at and Stop until. Hover over a projection for its timestamp and countdown, or the current dot for both. History rounds the Recent legend and shows the precise rate on hover.
- History and Upcoming Dates omit the separate Run out at and Stop until rows.

## 2.9.1 — 2026-12-03

- Pressing Return in the API credits editor now saves the full amount on the first try, including the last cent entered.

## 2.9.0 — 2026-12-03

- Sync API credits and reminder times, manual reset estimates, planned idle time and Codex credit expirations across Macs using iCloud key-value storage. Review conflicting existing values in Pace.

## 2.8.0 — 2026-12-03

- Track a manually checked USD API credit balance and optional expiration on Upcoming Dates. During the final seven days, Pace reminds you at most once every 24 hours to check a stale positive balance.
- Reserve the full rendered width of the 100% tick label on the History chart.

## 2.7.0 — 2026-12-03

- Combine weekly position and recent usage in four pace states. Confirm rate-driven changes for 10 minutes and show the distance from even pace when catching up or able to speed up.

## 2.6.5 — 2026-12-02

- Show the recent usage rate and remaining hourly budget in the History chart legend when a pace estimate is available.

## 2.6.4 — 2026-12-02

- Clicking the chart in an unfocused window brings Codex Pace forward. Click again to cycle to the next chart.

## 2.6.3 — 2026-12-02

- Show recent usage and the remaining budget as hourly rates. A 59-minute sample uses the same tooltip labels as a full hour.

## 2.6.2 — 2026-12-02

- Shorten the pace tooltip to last-hour usage and the remaining hourly rate. Mark last-hour usage as estimated when readings cover less than an hour.

## 2.6.1 — 2026-12-02

- Hover over the slowdown percentage to see the recent hourly usage rate and sample duration, the remaining allowance and active time, and the hourly rate that fits that budget.

## 2.6.0 — 2026-12-02

- Show how much to cut recent usage per hour to reach the reset. Show 0% when the recent rate is sustainable.
- Use the same recent rate for Run out at and hide seven-day timing advice when it conflicts with the new guidance.

## 2.5.6 — 2026-12-02

- Show the current even-pace percentage in the History legend and rename “Other windows” to “Previous.”

## 2.5.5 — 2026-12-01

- Show the current week and a live Now marker in Upcoming Dates, even at 0% weekly usage remaining.

## 2.5.4 — 2026-12-01

- Draw History’s Even pace line from 100% at the current window’s start to 0% at the planned stopping time. The header continues to use a full seven-day week.

## 2.5.3 — 2026-12-01

- Use a checkout’s configured signing identity for builds and in-app updates so macOS can recognize Codex Pace across releases and retain Documents access. Once installed with a certificate, Codex Pace checks that each update satisfies the installed app’s signing requirement.

## 2.5.2 — 2026-12-01

- Use the same seven-day scale, pacing deadline, and live time in History and the header. Keep earlier windows visible and start the dashed line when the current window opened.

## 2.5.1 — 2026-12-01

- Anchor History’s even-pace line at 100% when the current allowance window opened and 0% at the estimated or reported reset. Earlier readings stay visible.
- Remove the Upcoming Dates heading and checkbox. Projected seven-day bands are always visible when the next reset is known.

## 2.5.0 — 2026-12-01

- Add Upcoming Dates as the fourth chart view. Overlay projected seven-day windows on the next reset and the known banked-reset and credit expiration dates.

## 2.4.0 — 2026-12-01

- Click the comparison chart to cycle through Bars, Timeline, and weekly usage History. History shows timestamped readings from local Codex session logs alongside the even-pace reference.

## 2.3.0 — 2026-11-30

- Add Update and Relaunch to the version popover for source installs. It fast-forwards a clean main checkout, builds the update, and reopens Codex Pace.

## 2.2.3 — 2026-11-13

- Remove the inline “Edit” button from Planned idle. The moon button opens the editor.

## 2.2.2 — 2026-11-13

- Hide “Stop until” when it matches the displayed “Reset at” timestamp.

## 2.2.1 — 2026-11-13

- Allow the usage-credit alert to appear after relaunch on a new confirmed credit decrease. An active snooze still carries across relaunches.

## 2.2.0 — 2026-11-13

- Add a 30-minute snooze to the included-usage exhaustion alert. The alert can return on the next confirmed credit decrease after the snooze expires.

## 2.1.1 — 2026-11-12

- Preserve planned idle hours across ordinary refreshes, corrected deadlines, pacing-target changes, and temporarily missing account information. Continue clearing on a detected usage reset, completed weekly rollover, or confirmed account switch.

## 2.1.0 — 2026-11-12

- Automatically clear saved idle hours and any open editor draft when a usage reset is detected, including resets detected after relaunch.

- Add a manual planned-idle-hours editor, active-time countdown, and adjusted pace, bars, and runout projections. Save the estimate for the current account and pacing target, with edit/clear controls and automatic clearing on reset.

## 2.0.14 — 2026-11-10

- Remove leading zeroes from countdown numbers while preserving their fixed-width, right-aligned columns.

## 2.0.13 — 2026-11-09

- Keep the left edge anchored when switching between 1× and 2× so repeated toggles no longer move the window rightward. Preserve the onscreen adjustment when expanding near a display's right edge.

## 2.0.12 — 2026-11-06

- Hide "Reset at" while counting down to "Reset expires".
- Sort the usage-credit row among banked resets by expiration, earliest first, with undated rows after dated rows.

## 2.0.11 — 2026-11-05

- Rename "Reset expiry" to "Reset expires" and "to expiry" to "to expiration".
- Omit Banked reset rows whose expiration is already displayed as Reset expires, retaining other resets and missing-detail disclosures.

## 2.0.10 — 2026-10-28

- Grow and shrink the main window when displayed rows change, preserving its width and scale. Update the manual-resize aspect ratio to the fitted content and scroll when the screen height is reached.
- Hide Time ahead while Reset by (est.) is visible; retain Stop until and restore Time ahead when the estimate row disappears.

## 2.0.9 — 2026-10-27

- Lock the main window's content aspect ratio during manual resizing. Opening the window and selecting a 1×/2× preset establish the ratio; subsequent content updates preserve it and the chosen window size.

## 2.0.8 — 2026-10-26 (retrospective version correction)

- Show Run out at before Stop until when its date is earlier. Preserve the previous order otherwise.
- The build containing this change retained the 2.0.7 version label in error.

## 2.0.7 — 2026-10-25

- Show two decimal places for pace percentages with an absolute value below 1.0%, with the pace label and color following that displayed precision.

## 2.0.6 — 2026-10-25

- Keep the entire timeline diamond visible at either endpoint while centering it on the exact time mark.
- Show two decimal places for time remaining below 1.0%, including manual reset estimates and the menu bar.

## 2.0.5 — 2026-10-25

- Center the timeline diamond on the exact elapsed-time mark, including at either endpoint, without clipping its edges.

- Omit leading zero hours and minutes from countdowns, including Time ahead. Show the first visible unit without zero padding and preserve the aligned unit columns.

## 2.0.4 — 2026-10-25

- Rename the center pill for a manual reset estimate from "to estimate" to "early reset".

## 2.0.3 — 2026-10-25

- Hide the reported "Reset at" row while a manually entered reset estimate is active. Show it again when the estimate is removed or expires; retain banked-reset timing and the existing pacing calculations.

## 2.0.2 — 2026-10-24

- Increase letter spacing on the three large percentages so repeated digits such as `77%` remain visually separated.
- Use the same middle dot between the date and time in every row, including credit expiration.
- Anchor every date separator to the same horizontal position, with fixed date and time fields. Keep timer line heights and baselines stable across changing digits to prevent pixel movement and uneven row spacing.
- Use four-point gaps within percentage/pill and bar/bar pairs, and a shared eleven-point visible gap around the toolbar, metric group, bars, and timing rows. Account for invisible font leading in layout. Keep the release version at 2.0.2.
- Use lowercase ten-point metric-pill labels, horizontal interior padding of seven points, and vertical interior padding of two points.

## 2.0.1 — 2026-10-24

- Widen the shared countdown unit cells to fit the system font's full `m`, preventing its right edge from clipping while keeping day, hour, minute, and second columns aligned.

## 2.0.0 — 2026-10-24

- Build 57: keep build details open across timer and update-status changes by giving only the visible layout ownership of its popover. Fix the timeline fill to the explicit usage blue and use a black-filled, white-outlined diamond. Keep the application version at 2.0.0.
- Replace the window and menu popover with the approved compact 466-point, three-column layout. Use Seravek Medium for the primary percentages with a system-font fallback, and matching system typography for labels, countdowns, and dates.
- Keep countdown unit positions aligned, center the shared hours/minutes/seconds block with an optional day prefix, and move it 14 points right. Use equal six-point peer gaps and remove horizontal section dividers.
- Match the Usage left and Week left pills to their unlabeled bars; retain the alternate timeline without a Week label. Rename the main timing rows Stop until, Run out at, and Reset at.
- Color the usage and time percentages to match their blue/purple pills and bars. Reduce each bar to 50 segments, align separators to physical pixels, and replace the timeline's vertical time marker with a small diamond.
- Combine usage credits, their expiration countdown, and the clickable expiration date on one row. Show whole credits at 1,000 or more and two decimals below 1,000; preserve the original reading for accounting, alerts, and help text. Interpret saved expiration dates as midnight at the start of the selected local date, including daylight-saving transitions.
- Always show available banked resets as individual Banked reset rows, retaining unknown-expiration and omitted-detail disclosures. Remove the collapsible section, count badge, and disclosure arrow.
- Move version/update details to the toolbar, combine update status and build-detail access in one icon, and use a circled X to quit. Retain resizable windows, the 1×/2× presets, editors, refresh, update checks, pacing behavior, and alerts.
- Fit the main window once after the first usage reading arrives, so a full relaunch shows every initial row. Preserve manual sizing while waiting and avoid resizing on subsequent content updates.
- Breaking interface changes: the layout and credit-date cutoff replace the previous presentation, and the obsolete showsBankedResetsInitially view initializer argument is removed.

## 1.17.1 — 2026-10-24

- Stop layout measurements from resizing the main window, preventing snap-back and flicker during manual resizing and preset changes. Fit the main window only on opening or an explicit 1×/2× selection; content updates preserve its size.

## 1.17.0 — 2026-10-24

- Allow manual resizing of the main window with continuous content scaling by width and vertical scrolling when needed. Keep 1× and 2× as quick size presets.
- Hide Stoppage time when the active countdown targets a banked reset's expiration; retain it for weekly resets and manual estimates.
- Enlarge countdown values in the main window and menu popover while preserving aligned day, hour, minute, and second columns.

## 1.16.0 — 2026-10-24

- Refresh the native window and menu popover with ABCAreal typography, aligned countdowns with seconds, quieter timestamps and build details, a toolbar update countdown, and compact metadata. Retain the reset/credit editors, paired-bar/timeline toggle, and banked-reset disclosure.
- Put usage remaining before time remaining in the top metrics and menu-bar text.
- Load locally supplied ABCAreal fonts as process-local resources; keep licensed font binaries out of the public source repository and use the system font when absent.

## 1.15.0 — 2026-10-23

- Target the earliest banked-reset expiration, manual estimate, or weekly reset consistently across time remaining, menu-bar percentages, both bar views, pace, and pace timing. Label expiration and estimate targets explicitly, retain the seven-day percentage scale, and show the regular weekly reset separately.
- Warn at 12, 11, …, 1 hour before each available banked reset expires with a persistent foreground window, sound, and attention request. Group simultaneous warnings, retain hourly warning history across relaunches for known accounts, and stop warnings when fresh readings show a reset is no longer available. Refresh failures preserve warnings with availability labeled as last confirmed; missed hours produce one current warning.

## 1.14.0 — 2026-10-17

- Show a separate, nonblocking alert when a fresh weekly usage reading returns to exactly 100% remaining. Repeated full readings do not repeat the alert; saved readings for each known account preserve detection across relaunches.

## 1.13.0 — 2026-10-14

- Refresh every 15 seconds at a displayed 1% or 0% weekly usage remaining; keep 60-second updates at 2% or higher, including the next-update countdown and projection timestamp.
- Show a separate, nonblocking alert once per exhaustion period when Codex confirms included usage is unavailable and a fresh reading shows a lower usage-credit balance for the same account and weekly window. A displayed 0% alone does not trigger an alert; missing confirmation or balance data remains unknown.

## 1.12.2 – 2026-10-12
- Change refresh interval from 120 seconds to 60 seconds.

## 1.12.1 — 2026-10-01

- Label the manual usage-credit date as an expiration date throughout the display and editor.
- Clarify that usage-credit expiration dates are manually entered, separate from Codex-reported banked reset expirations.

## 1.12.0 — 2026-10-01

- Show live usage credits separately from weekly pacing and banked resets, with last-known labeling after refresh failures.
- Add editable, removable local calendar-date expiration notes without assuming a universal expiration or a gift ledger.

## 1.11.1 — 2026-10-01 retrospective baseline

- Adopt the estimated semantic version for existing capabilities through `b2bbfb8563a5`.
- See [the baseline rationale](docs/VERSION_BASELINE.md) for feature batches, fixes, uncertainty, and history anchors. This does not assert a historical or externally published release.
