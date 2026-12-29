<p align="center"><a href="https://solarityai.com"><img src="docs/assets/solarity-ai-logo.png" alt="Solarity AI" height="44"></a></p>

# Pantheon: AI Weekly Usage Widget

**Live demo:** https://solarity-ai.github.io/pantheon-ai-weekly-usage-widgets/

<p align="center"><b>by <a href="https://solarityai.com">Solarity AI</a>™</b> · Always Better.</p>

[![Tests](https://img.shields.io/github/actions/workflow/status/Solarity-AI/pantheon-ai-weekly-usage-widgets/ci.yml?branch=main&label=tests)](https://github.com/Solarity-AI/pantheon-ai-weekly-usage-widgets/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/Solarity-AI/pantheon-ai-weekly-usage-widgets?label=release)](https://github.com/Solarity-AI/pantheon-ai-weekly-usage-widgets/releases/latest)
[![Website](https://img.shields.io/website?url=https%3A%2F%2Fsolarity-ai.github.io%2Fpantheon-ai-weekly-usage-widgets%2F&label=website)](https://solarity-ai.github.io/pantheon-ai-weekly-usage-widgets/)
[![Windows 11](https://img.shields.io/badge/Windows-11-0078D4)](#requirements)

<!-- solarity-loc:start -->
![~13k lines of code](.github/badges/lines-of-code.svg)
<!-- solarity-loc:end -->

**Pantheon** puts the weekly usage of your team's Claude, Codex, Antigravity and Grok accounts into 1 pill on the Windows taskbar. It reads each account's quotas from Olympus, so 1 widget on 1 PC shows every seat on every machine, and when each one runs out at its current pace.

**[Download the latest release](https://github.com/Solarity-AI/pantheon-ai-weekly-usage-widgets/releases/latest)** · [Changelog](CHANGELOG.md) · [What is proven](docs/what-is-proven.md)

<img src="docs/images/pantheon-overview-1536.png" width="720" alt="Pantheon’s full-screen usage table showing 8 example accounts and both Antigravity pools.">

## Quick start

Download [**ai-usage-taskbar-widgets.zip**](https://github.com/Solarity-AI/pantheon-ai-weekly-usage-widgets/releases/latest/download/ai-usage-taskbar-widgets.zip), unzip it and double-click **Install Pantheon widget.cmd**. Details in [Install](#install).

## Start with 1 command

```powershell
powershell -NoProfile -STA -ExecutionPolicy Bypass -File pantheon-widget/pantheon-widget.ps1 --render dist/demo
```

On a fresh clone in Windows, this draws the pill and the overview with sample readings and saves 36 pictures in `dist/demo`. It needs no account and no token, installs nothing and shows no window.

## What you get

- **A pill on the taskbar.** It shows each account's full name and a colour-coded weekly percentage, in the System Stats pill's size, highest weekly use first. Ties go by account name, and unknown readings come last. Antigravity shows both of its weekly pools side by side under its name: "G" for Gemini and "C" for Claude and GPT (the tooltip names them in full). An asterisk marks a saved or older reading. Hover over the pill to see its age. A dash means no percentage is available for the current week. If a reading has no reset time, Pantheon keeps it for up to 7 days from the observation.
- **An overview on click.** It fills the screen above the taskbar. Each row shows the account, machine or seat, weekly usage, the weekly reset, how much of the weekly limit was used in the last 6 and 24 hours, 5-hour usage, today's score, pace and the age of the reading. Grok’s row includes the plan, window duration, extra spend and cap. Its detail also shows prepaid credit. A limit the provider omits says “not offered”. Antigravity has separate rows for its Gemini and its Claude and GPT pools. Pantheon uses the newest readable observation it can match to each account, so a closed app on another machine cannot replace a measured percentage.
- **Weekly forecast.** Runs out shows when usage will reach 100% at the last 2 hours’ pace, in your local time. Before reset shows how early that is in amber. A check means the limit should last until the reset. “Used up” means the limit has been reached. “No history” means Olympus needs more readings. “Stale” means it needs a fresh reading. A **~** marks a shorter sample. Hover over either value or open the account to see both the 2-hour and 24-hour forecasts in percentage points per hour.
- **Details per account.** Click a row for its limits, its weekly usage history and the 6 parts of today's score with the points each lost. The score (0–100, green from 80, amber from 50, plain text below) comes from Company Dashboard; the pill keeps showing weekly usage only.
- **Alerts.** Windows notifications at 75% and 90% weekly use, tracked per seat.
- **Light and dark themes**, following Windows, with per-monitor DPI. The pill hides while a full-screen app is in front.

<p>
  <img src="docs/images/pantheon-pill-1536.png" height="44" alt="Pantheon pill on the taskbar with a weekly percentage per account">
</p>

To save the current pill and overview without opening the widget, run this in Windows PowerShell. It collects readings once, follows the Windows theme and writes `pill.png` and `overview.png` to the folder you choose. The overview uses the work area of the primary monitor.

```powershell
powershell -NoProfile -STA -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\PantheonWidget\pantheon-widget.ps1" -Snapshot ".\Pantheon snapshots"
```

## Requirements

The Pantheon widget is free to download and use, but live quota readings require a **usage service account** — either an Olympus account on a team instance or your own self-hosted Olympus-compatible service (`olympus_url` below). Solarity AI's hosted Olympus instance is not open for public self-signup. To try the widget with sample data and no account or token, use the `--render dist/demo` command above.

- Windows 11, with the built-in **Windows PowerShell 5.1**. Windows 10 has it too, but no test run there is recorded yet. Nothing to install, no admin rights.
- **Usage service account and read-only token:** live readings require an account on an Olympus usage service (or your own self-hosted Olympus-compatible endpoint). Once you have access to that service, open the token page from the widget, create a token in Olympus Settings → AI tool access with only the `olympus.read` permission, and paste it into the widget. Windows encrypts the saved token for the signed-in user.
- **Seat list:** drop a local `seats.json` in `%LOCALAPPDATA%\PantheonWidget` (or point `"seats_file"` in `settings.json` or `PANTHEON_SEATS_FILE` at a JSON file with `{"seats":[{"id":"alpha","name":"Alpha","tool":"claude","collector":"pc-1","machine":"Office"}]}` or Company Dashboard's `{"accounts":[...]}` format) — no GitHub CLI required. Teams using Company Dashboard can still use GitHub CLI or `PANTHEON_REGISTRY_DIR`.
- **Optional, for today's scores:** right-click the pill, choose *Set dashboard score token...* and paste the Company Dashboard score token. It is stored the same way, in its own file, and is sent only to Company Dashboard.
- **Optional, for self-hosted services:** set `"olympus_url"` and/or `"dashboard_url"` in `%LOCALAPPDATA%\PantheonWidget\settings.json` (or `PANTHEON_OLYMPUS_URL` / `PANTHEON_DASHBOARD_URL`) to point Pantheon at your team's own `https://` (or `http://localhost`) endpoints. Invalid or non-HTTPS remote addresses fail closed without sending tokens.

## Install

1. Download [**ai-usage-taskbar-widgets.zip**](https://github.com/Solarity-AI/pantheon-ai-weekly-usage-widgets/releases/latest/download/ai-usage-taskbar-widgets.zip) from the [latest release](https://github.com/Solarity-AI/pantheon-ai-weekly-usage-widgets/releases/latest) and unzip it anywhere. To check the download, compare `Get-FileHash` with the release's `SHA256SUMS.txt`.
2. In the unzipped folder, double-click **Install Pantheon widget.cmd**. If Windows asks whether to run a file from the internet, choose **Run** (or **More info → Run anyway**).

Prefer a terminal? Open the unzipped folder in one (on Windows 11, right-click an empty spot and choose **Open in Terminal**), then run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\pantheon-widget\install.ps1
```

The installer copies the widget to `%LOCALAPPDATA%\PantheonWidget`. It adds a Startup shortcut, a Start menu entry and a per-user watchdog task (every 5 minutes it restarts the widget if it stopped or hung, but never after *Exit* or with *Start with Windows* off), then starts the widget. Running it again updates the widget in place and keeps your settings. An update keeps the installed version until the new one has started: if the update fails part-way, or the new widget does not stay running, the previous version is put back and restarted. `-ExecutionPolicy Bypass` applies to that one command only; it changes no system setting.

**Updates:** the installer adds an hourly check, the per-user task "Pantheon usage widget release update", which starts 1 hour after the install. It installs a new release when there is one, after checking it against `SHA256SUMS.txt`, and keeps your settings. If the PC is off or asleep when a check is due, it runs at the next sign-in or wake. Its log is `%LOCALAPPDATA%\Solarity\widget-updates\pantheon-usage-widget\update.log`. Turn it off with the command below (running the installer again turns it back on):

```powershell
schtasks /Delete /TN "Pantheon usage widget release update" /F
```

**macOS and Linux updates:** `macos/install.sh` (the menu-bar app) and `linux/install.sh` (the GNOME extension) also turn on an hourly release check, run by `shared/widget-release-update.sh`: a LaunchAgent on macOS, a systemd user timer (or a crontab line) on Linux, at the minute of the install. A newer release's own installer runs and keeps your settings. The log is `~/Library/Application Support/Solarity/widget-updates/pantheon-usage-widget/update.log` on macOS and `~/.local/state/solarity/widget-updates/pantheon-usage-widget/update.log` on Linux. `macos/uninstall.sh` or `linux/uninstall.sh` turns it off; to keep the widget, run `sh shared/widget-release-update.sh --unregister --widget "Pantheon usage widget"` from the repo folder. A copy installed before 1.21.0 gets the hourly check after its installer runs once more.

## Uninstall

Right-click the pill → **Uninstall…**, or run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\PantheonWidget\uninstall.ps1"
```

This stops the widget and removes its watchdog task, hourly release check, folder, Startup shortcut and Start menu entry. Add `-KeepData` to keep settings and history.

**Had the older single-account widgets?** Earlier releases also shipped separate Claude, Codex and Antigravity widgets. Pantheon replaces them. If one is still installed, remove it with its own uninstaller, for example:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\ClaudeUsageWidget\uninstall.ps1"
```

(`CodexUsageWidget` and `AntigravityUsageWidget` work the same way.)

## How it works

- Pantheon's collector (`pantheon-usage.ps1`) runs in a hidden PowerShell process every minute. It reads the seat list from a local `seats.json` file or Company Dashboard and asks Olympus (`olympus_ai_usage`, read-only) for the latest quota readings. It never connects to the individual machines.
- The Olympus token goes only to Olympus and the score token only to Company Dashboard. Neither is logged, cached in plain text or passed on a command line.
- Local files live in `%LOCALAPPDATA%\PantheonWidget`: `settings.json`, `seat-readings.json` (cached Olympus readings and weekly history), `seat-registry.json`, `day-scores.json`, `alerts.json`, `olympus-token.dpapi`, `day-scores-token.dpapi`, and `widget.log`.
- The pace compares each account's use with even use over the week and says when the allowance runs out at the current speed. It is an estimate from the readings, not an official forecast.

## Troubleshooting

- **Nothing appears after installing.** Run the installer again and read its last lines. `widget.log` in the widget's folder (right-click → *Open data folder*) has the details.
- **"Olympus refused the token".** Create a current read-only token with `olympus.read` access and add it again.
- **Antivirus quarantined a script.** Restore it from quarantine, or run the installer again; it reinstalls only what is missing.
- **Installed from an app's built-in terminal (for example the Claude desktop app).** Some app terminals redirect `%LOCALAPPDATA%` into a private sandbox. The installer notices and re-runs itself through a temporary Windows scheduled task, so the widget lands in your real profile and starts with Windows.

## Develop

| Command | What it does |
|---|---|
| `powershell -NoProfile -ExecutionPolicy Bypass -File tools\sync.ps1` | Regenerates the shared strip block in `pantheon-widget\pantheon-widget.ps1` from `shared\WidgetStrip.cs` and copies the release updater `shared\widget-release-update.ps1` into `pantheon-widget\`; checks that every script parses and has a UTF-8 BOM |
| `powershell -NoProfile -ExecutionPolicy Bypass -File tools\package.ps1` | Builds the release zip and checksum in `dist\`; checks that the version matches `CHANGELOG.md` |
| `powershell -NoProfile -ExecutionPolicy Bypass -File tools\verify.ps1` | What CI runs: `tests\run-tests.ps1`, then `tools\lint.ps1` (skipped with a warning when PSScriptAnalyzer is missing locally), then the privacy check `tools/privacy-check.sh` |
| `powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-tests.ps1` | The tests alone: `sync.ps1 -Check`, the version and packaging check, the release updater test, then the widget core suite and the Pantheon suite (`-Suite Core` or `-Suite Pantheon` for one) |
| `powershell -NoProfile -STA -ExecutionPolicy Bypass -File pantheon-widget\pantheon-widget.ps1 --render <folder> [--monitor <W>x<H>] [--work-area <W>x<H>] [--scales <n>,<n>]` | PNG renders of the pill and the overview for fixture readings in both themes, plus `render.txt` and `card-sizes.txt`; draws nothing on screen and writes nothing to the widget's folder |
| `powershell -NoProfile -ExecutionPolicy Bypass -File tools\lint.ps1` | PSScriptAnalyzer with `PSScriptAnalyzerSettings.psd1`; needs `Install-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -Scope CurrentUser` once |

An installed widget can keep running while the tests run: they use their own app name and a fake `LOCALAPPDATA`. Scripts must stay compatible with Windows PowerShell 5.1 and saved as UTF-8 with BOM.

**Releasing a version:** raise `$script:Version` in `pantheon-widget\pantheon-widget.ps1`, add a section for it at the top of `CHANGELOG.md` and merge. Merging the new numbered heading to `main` starts the **Release** workflow (a `v<version>` tag push still works too); it tests again, builds the zip and `SHA256SUMS.txt` (`tools\package.ps1`), and publishes the release with that version's changelog section as its notes.

## License

Free to download and use, personally or inside your organization, under the [Solarity AI Use License](LICENSE). Selling, redistributing or publishing modified versions needs written permission from Solarity AI LLC.

Not affiliated with Anthropic, OpenAI or Google; Claude, Codex, Antigravity and Gemini are their respective trademarks.

---
Made by [Solarity AI](https://solarityai.com) · Always Better.
© 2026 Solarity AI LLC. Solarity AI™ and the Solarity AI logo are trademarks of Solarity AI LLC. Free to use under the [Solarity AI Use License](LICENSE); see [TRADEMARKS.md](TRADEMARKS.md).
