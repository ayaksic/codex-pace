# Codex Pace

I got tired of looking at my remaining Codex allowance and trying to figure out whether it was going to last me the rest of the week.

Having 40% left on Wednesday might be perfectly fine. It depends on when your allowance resets, how much work you have planned and how quickly you've been using it.

I built Codex Pace to take some of the guesswork out of that.

Codex Pace is a native macOS application that tracks your weekly Codex allowance, learns your usage patterns and estimates when you're likely to run out.

![Codex Pace History showing remaining allowance, target consumption and projected runout](docs/history.png)

In this example, I have **38%** of my allowance left. Based on my usual working patterns, I should have **50.5%** left. If I continue at the projected rate, I'll run out about five hours before my next reset.

I can slow down, take a break or decide I'm comfortable spending credits. Pace leaves that decision to me.

## How it works

Codex Pace lives in your menu bar. A reading of `82% / 83.0%` means you have 82% of your weekly allowance left and approximately 83% of your available time remaining on a seven-day scale.

Open the application for a more detailed picture.

### History

The History chart shows how your allowance has changed throughout the week.

| Indicator | What it tells you |
|---|---|
| **Current** | How much of your allowance remains. |
| **Target** | How much you should have left to stay on pace. |
| **Ghost** | How much you had left at the same point during your previous recorded week. |
| **Runout** | When you're projected to exhaust your allowance. |
| **Pause** | How long a break would bring you back on target. |

Once it has enough history, Pace uses **Adaptive** pacing. It learns when you typically work, when you're usually away and how quickly you consume your allowance at different times of day.

That's why your remaining time and your target allowance can be different. If you normally do most of your work in the evening, Pace can reserve more of your allowance for those hours.

Until then, **All hours** spreads your allowance evenly.

Forecasts are estimates. They'll change as your usage changes.

### Timeline

Timeline gives you a simpler comparison of remaining allowance and remaining time. It also shows upcoming resets and credit expirations.

Timeline uses your recent consumption rate to estimate when you'll run out. Adaptive History also considers your longer-term usage patterns, so the two estimates can differ.

### Patterns and workload

Explore when you use Codex most heavily, how your consumption varies throughout the week and how much token activity your sessions generate.

See the [user guide](docs/guide.md) for a detailed explanation of the calculations, charts and controls.

## Resets and credits

You can tell Pace when you expect to be away from Codex or when you anticipate an early reset. It adjusts your available time and spending budget accordingly.

Pace can also:

- Alert you when your weekly allowance returns to 100%.
- Warn you when a banked reset is approaching expiration.
- Detect when you've started spending Codex credits.
- Show your remaining credit balance in the menu bar and estimate how long it will last.
- Remind you to check manually recorded API credit balances and expiration dates.

Codex credits and API credits are separate. Pace reads your Codex credit balance automatically. You enter your API credit balance yourself.

**Pace never stops your work or applies a reset on your behalf.**

## Build and install

You'll need macOS 13 or later, Swift 6, Git, Python 3 and a local Codex installation signed in to an account with a weekly allowance. Reading compressed session history also requires `zstd`.

To try Pace without installing it, run the following commands in Terminal. The built-in updater expects the repository at this location.

```sh
git clone https://github.com/ayaksic/codex-pace.git ~/Documents/codex-pace
cd ~/Documents/codex-pace
./Scripts/build-app.sh
open "dist/Codex Pace.app"
```

To install Pace permanently, run:

```sh
./Scripts/install.sh
```

This builds the application, installs it in `/Applications`, verifies its signature and configures it to open at login.

Click the status icon in the toolbar to check for updates. **Update and Relaunch** downloads the latest changes from `main` and rebuilds the installed application. The local checkout must be clean.

See [signing and updates](docs/guide.md#signing-and-updates) if macOS repeatedly requests access to your Documents folder.

### Command line

The build also includes a command-line utility.

```sh
dist/bin/codex-pace
```

For JSON output:

```sh
dist/bin/codex-pace --json
```

## Data and privacy

Codex Pace uses your existing Codex login to retrieve allowance and credit information through the local Codex app server. It reads local session logs to reconstruct your usage history.

**Usage history is retained on your Mac indefinitely**, even if you delete the original session logs. The database does not contain message bodies or authentication tokens.

Pace checks GitHub for application updates. Builds configured for iCloud synchronization can also share selected settings and summarized activity between Macs.

See [local data](docs/guide.md#local-data) and [iCloud synchronization](docs/guide.md#icloud-sync) for details.

## License

[MIT](LICENSE) · [Changelog](CHANGELOG.md)

Codex Pace is an independent community project. It has no affiliation with or endorsement from OpenAI. Codex and OpenAI are trademarks of their respective owners.
