# Codex Pace

Codex Pace is a native macOS app that estimates whether your weekly Codex allowance will last until reset. Check the menu bar for a quick reading, or open **History** to see when you might run out and how long a break would put you back on target.

![Adaptive History with sample readings showing 38% left against a 50.5% target and a projected runout before reset](docs/history.png)

In this example, **38%** of the allowance remains. The pink target line says you'd have **50.5%** left if you were on pace. That's a gap of **12.5 percentage points**. Pace forecasts **5.98%** of the weekly allowance over the next six hours against a **5.03%** budget. Keeping that pattern would put runout on August 22, a few hours before reset.

[Build](#build) · [Install](#install) · [User guide](docs/guide.md) · [Changelog](CHANGELOG.md)

## Build

You'll need macOS 13 or later, a Swift 6 toolchain, Git, Python 3 and a local Codex installation signed in to an account with a weekly allowance. For compressed session history, you'll also need `zstd`.

To try Pace without installing it, run these commands in Terminal. The in-app updater expects this checkout location.

```sh
git clone https://github.com/ayaksic/codex-pace.git ~/Documents/codex-pace
cd ~/Documents/codex-pace
./Scripts/build-app.sh
open "dist/Codex Pace.app"
```

The build also creates a terminal report. Run `dist/bin/codex-pace` for text or `dist/bin/codex-pace --json` for JSON.

## Install

For a permanent installation, run `./Scripts/install.sh` from the checkout. It rebuilds the app, copies it to `/Applications/Codex Pace.app`, verifies the signature and launches it. It also installs `~/Library/LaunchAgents/com.andrew.codex-pace.plist` so Pace opens at login.

Click the status icon in the toolbar to check for updates. **Update and Relaunch** advances a clean `main` checkout to `origin/main` and rebuilds the installed app. See [signing and updates](docs/guide.md#signing-and-updates) if macOS repeatedly asks for Documents access.

## Read your pace

The menu bar shows **allowance left / time left**. For example, `82% / 83.0%` means 82% of your allowance remains with about 83% of the week to go. Closing the window leaves Pace running. Click the Dock icon to bring it back.

**History** opens with **Adaptive** pacing by default. It learns when you usually work and how quickly you spend your allowance at different hours. Switch to **All hours** for a steady target across the week.

| In History | What to look for |
| --- | --- |
| **Current** | The blue line tracks your balance. Below the pink **Target** means you've spent more than planned. |
| **Ghost** | The gray line shows the previous observed week at the same elapsed time. |
| **Recent** and **1h budget** | Compare your measured hourly rate with what you can spend in the next hour. |
| **Runout** | The orange dot marks when Pace expects your allowance to reach zero. |
| **Pause** | How long it would take the target to reach your current balance if you stopped spending now. Hover for the time to resume. |

Hover over the chart to compare balances or over a shaded band to see quiet hours in Eastern time. Open **Patterns** to explore allowance use and token activity. The [guide](docs/guide.md) explains why the forecast can differ from your recent rate.

Click **History** to switch to **Timeline**. The button shows the current view. Click it again to return to History.

The menu to the left of **Timeline** offers **One bar**, **Two bars** and **Dates**, in that order. Choose **Dates** to see upcoming resets and expirations. During credit spending, **Credits** appears fourth. Switching views keeps your pacing and layout choices. Click **Workload** to the right of the toggle to see token activity.

## Resets and credits

- Use the moon button to set aside time you plan to be away before reset. Use the calendar and clock to enter an expected early reset.
- Pace alerts you when your allowance returns to 100% and warns you during the final 12 hours of a banked reset. You apply banked resets yourself in Codex.
- At 0%, Pace watches for a confirmed drop in your Codex credit balance. It can alert you and estimate how long those credits will last. **Pace never stops active work.**
- API credits are separate. Use the dollar sign to record a balance and expiration manually. Pace doesn't monitor API billing.

## Data and privacy

Pace calls the local Codex app server's read-only `account/rateLimits/read` method using your existing login. It reads local session logs for history and keeps usage records on this Mac indefinitely, even after you remove the logs. The database excludes message bodies and authentication tokens.

Pace checks GitHub for updates. Builds with iCloud sync enabled also share selected settings and summarized activity between Macs. See [local data](docs/guide.md#local-data) and [iCloud sync](docs/guide.md#icloud-sync) for storage locations, shared fields and setup.

## License

[MIT](LICENSE). Codex Pace is an independent community project. It has no affiliation with or endorsement from OpenAI. Codex and OpenAI are trademarks of their respective owners.
