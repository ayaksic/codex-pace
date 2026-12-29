# Codex Pace

If I have 20% of my weekly Codex allowance left, can I keep working tonight and still make it to tomorrow's reset?

I built **Codex Pace** to answer that question. It's a free, open-source macOS menu bar app that tracks your OpenAI Codex usage, learns when you work and forecasts when you might run out.

[Build and install](#build-and-install) · [User guide](docs/guide.md) · [Release notes](CHANGELOG.md) · [How Pace evolved](https://www.yaksic.com/projects#codex-pace)

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/history-light.png">
  <img src="docs/history.png" alt="History with 20% left. The blue forecast reaches reset with 3.82% left. The amber line runs out at 11:37 AM.">
</picture>

In this example, the blue forecast says I'll have **3.82% left** at the estimated **7 PM reset**. But I've had an unusually busy couple of hours. If I gradually ease back into my usual routine, the amber line shows I could run out at **11:37 AM**, more than seven hours early.

That gives me time to decide whether to slow down, take a break or use credits. All screenshots use sample data.

## How it works

The menu bar compares your remaining allowance with your remaining time. Open History to see how quickly you're using that allowance.

### History

| Indicator | What it tells you |
|---|---|
| **Current** | How much allowance you have left. |
| **Ghost** | How much you had left at this point in the previous recorded period. |
| **Target** | How much you should have left to stay on pace. |
| **Forecast** | When you might run out or how much you might have left at reset. |
| **Tapering from** | How an unusually busy stretch could change that forecast. |
| **Pause** | How long a break would bring you back on target. |

**All hours** spreads your allowance evenly. Once Pace has enough history, it switches to **Adaptive**. It learns your quiet hours by day of the week and reserves more of your allowance for the hours when you usually do the most work.

During sustained heavy use, the dashed amber line starts at your two-hour average. That rate's influence halves every two active hours as your usual hourly pattern takes over. Quiet hours pause the taper. Your regular forecast and budget stay the same.

[See the forecast details](docs/forecast.png) · [How Pace decides when to show amber](docs/guide.md#budgets-and-forecasts)

### Patterns and workload

In the same example, my budget for the next six hours is **3.21%** of my weekly allowance. Pace expects me to use **6.82%**. Patterns shows when I usually spend the most.

<details>
<summary>See the six-hour budget and hourly usage heatmap</summary>

![Allowance patterns with a six-hour forecast 3.61 percentage points over budget, a three-hour breakdown and an hourly heatmap](docs/patterns.png)

</details>

Explore your [quiet hours and workload](docs/guide.md#patterns), including activity after your allowance runs out.

### Timeline

Timeline estimates runout from recent use. The Dates view puts weekly resets, banked resets and credit expirations on the same calendar.

<details>
<summary>See upcoming resets and expirations</summary>

![Timeline showing the next weekly reset, two banked reset expirations and a credit expiration](docs/dates.png)

</details>

## Resets and credits

If you [plan to take time off or expect an early reset](docs/guide.md#resets), Pace adjusts your budget. It can alert you when your allowance refills, when a banked reset is about to expire or when you start spending credits.

Pace reads your **Codex credit** balance automatically and estimates how long it will last. **API credits** are separate. You can enter that balance yourself and set a reminder to check it.

**Pace never stops your work or applies a reset on your behalf.**

## Build and install

Codex Pace is distributed as **source code**. You'll need macOS 13 or later, Swift 6, Git, Python 3 and a local Codex installation signed in to an account with a weekly allowance. Reading compressed session history also requires `zstd`.

### Try it without installing

Run these commands in Terminal. The built-in updater expects a clean checkout of `main` at this location.

```sh
git clone https://github.com/ayaksic/codex-pace.git ~/Documents/codex-pace
cd ~/Documents/codex-pace
./Scripts/build-app.sh
open "dist/Codex Pace.app"
```

<details>
<summary>Building from a GitHub release ZIP or tarball</summary>

Extract the [source archive](https://github.com/ayaksic/codex-pace/releases/latest) and open Terminal in the extracted folder. Run `./Scripts/build-app.sh`, then `open "dist/Codex Pace.app"` after the build succeeds. A source archive has no Git history, so use the clone instructions above if you want in-app updates.

In 3.18.0, the optional signing profile lookup can print `fatal: --local can only be used inside a git repository` in an extracted archive. The script continues with ad hoc signing. A successful build ends by printing the app and command-line tool paths.

</details>

### Install and update

To install in `/Applications` and launch Pace at login, quit the copy you opened above and run this in the cloned repository.

```sh
./Scripts/install.sh
```

The installer builds the app and verifies its signature. Click the status icon in the toolbar to check for updates. **Update and Relaunch** downloads the latest changes from `main` and rebuilds the installed application.

See [signing and updates](docs/guide.md#signing-and-updates) if macOS repeatedly requests access to your Documents folder.

### Command line

Run `dist/bin/codex-pace` for a usage summary or `dist/bin/codex-pace --json` for structured output.

## Data and privacy

Codex Pace uses your existing Codex login to retrieve allowance and credit information through the local Codex app server. It reads local session logs to reconstruct your usage history.

**Usage history is retained on your Mac indefinitely**, even if you delete the original session logs. The database does not contain message bodies or authentication tokens.

Pace checks GitHub for application updates. Builds configured for iCloud synchronization can also share selected settings and summarized activity between Macs.

See [local data](docs/guide.md#local-data) and [iCloud synchronization](docs/guide.md#icloud-sync) for details.

## License

[MIT](LICENSE)

Codex Pace is an independent community project. It has no affiliation with or endorsement from OpenAI. Codex and OpenAI are trademarks of their respective owners.
