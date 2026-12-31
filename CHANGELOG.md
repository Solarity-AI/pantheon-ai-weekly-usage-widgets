# Changelog

Each release is listed here, newest first. The version is `$script:Version` in `pantheon-widget\pantheon-widget.ps1`; merging a new version heading to `main` publishes it as a GitHub release with the downloadable zip.

## Unreleased

## 1.29.1 (2026-12-31)

**Fixed (Windows):** the pill no longer freezes, and no longer stays hidden, while a collector that timed out is being stopped on a PC at full load: that work now runs outside the window, with a limit of 20 seconds.

**Added (Windows):** `widget.log` names the reason of every hide and show of the pill, and the pill comes back by itself when something else hid its window.

**Added (Windows):** the watchdog treats a pill that is hidden for over 60 seconds with no full-screen window in front as a fault: it shows the window again or replaces the widget. Each fault, and scores older than an hour, is 1 line in `alarms.jsonl` in the widget folder.

## 1.29.0 (2026-12-30)

**Fixed (Windows):** the Pantheon overview fits a 1536 px laptop screen again on Mondays and Wednesdays: the longer line of a stale account no longer brings up a scroll bar (#713).

**Added (Windows):** `pantheon-usage.ps1` now writes a `collector-heartbeat` timestamp on every completed poll and `watchdog.ps1` monitors both UI and collector heartbeats, automatically replacing a stuck collector on the second consecutive stale check.

**Changed (Windows):** Pantheon now validates `accounts.json`, `machines.json`, and local `seats.json` fields on read and names the exact missing, renamed, or mistyped field instead of reporting a generic registry error.

**Changed (Windows):** Olympus quota requests now retry once after 500 ms on a timeout before falling back to saved readings, avoiding transient stale badges while still failing immediately on non-timeout errors like HTTP 401.

**Fixed (Windows):** a corrupt `settings.json` or non-string (`[]`/`{}`) `olympus_url`/`dashboard_url` now fails closed instead of falling back to Solarity's default servers, quoted/invalid `seats_file` paths fall back cleanly to the cached seat list, and Company Dashboard score failures now log a `warn: scores` line to `widget.log`.

**Fixed (Windows):** Pantheon's "Runs out" forecast now shows times in your PC's local time zone instead of hardcoding Central time.

**Fixed (Windows):** the hourly release updater (`widget-release-update.ps1`) now recovers cleanly from a corrupted `config.json` (logging a warning on `-Run` and letting `install.ps1` overwrite it) and from an abandoned per-widget mutex after a terminated run.

**Fixed (Windows):** the Pantheon collector now opts into TLS 1.2 on stock Windows PowerShell 5.1 before calling Olympus or Company Dashboard and serializes missing timestamps, non-Grok subscriptions, and unavailable score fields as JSON `null` instead of empty `{}` objects.

**Added (Windows):** Pantheon can now read its seat list directly from a local JSON file (`%LOCALAPPDATA%\PantheonWidget\seats.json`, `"seats_file"` in `settings.json`, or `PANTHEON_SEATS_FILE`) in standalone `{"seats":[...]}` / array or Company Dashboard `{"accounts":[...]}` format without GitHub CLI.

**Added (Windows):** `olympus_url` and `dashboard_url` in `settings.json` (or `PANTHEON_OLYMPUS_URL` / `PANTHEON_DASHBOARD_URL`) let any team point Pantheon at its own HTTPS usage service and score dashboard, failing closed without sending tokens on invalid or non-HTTPS remote addresses.

**Fixed (Windows):** Pantheon seat details now balance both columns across 360, 1536, and 2560 px with identical dark/light chart heights, unclipped weekday axes, full-contrast Y-axis ticks, amber projected-exhaustion forecast legends, clean 360 px forecast wraps, and WCAG AA contrast on light green limit chips and dark token-setup buttons.

**Fixed (Windows):** running `uninstall.ps1` from an app-sandboxed terminal no longer crashes with a file-in-use error while reading its Task Scheduler transcript log.

**Fixed (Windows):** Pantheon cards no longer clip their drop shadow into grey square corner wedges on light or dark themes, the 360 px overview fades smoothly into a footer divider with aligned row dots and top-aligned `Weekly` labels, wide overview rows have cleaner bottom clearance, and nearly-full (`99.72%`) detail limit chips render warm orange instead of red.

**Fixed (Windows):** seats that share a display label keep receiving their readings when Olympus names the account, and readings explicitly named for an unlisted account are no longer attributed to another seat.

**Fixed (Windows):** Claude weekly readings without a reset time now expire after 7 days just like other providers, and Claude Fable limits keep their reset time, alerts and burn-up chart across polls where Olympus omits `resetsAt`.

**Fixed (Windows):** readings from a collecting machine whose clock is up to 60 seconds ahead of your PC now stay fresh in the overview and taskbar pill and trigger threshold alerts on time instead of showing stale until local time catches up.

**Fixed (Windows):** a seat in the Company Dashboard registry that omits `olympusCollectors` or sets `otherNames` to `null` now loads cleanly instead of causing the whole seat registry to fail.

## 1.28.2 (2026-12-20)

**Fixed (Windows):** An account without a fresh reading (Kronos after its weekly reset) now says in the overview and its detail since when it has no fresh reading and why, including the error a collector reports, instead of only "read 1d ago" and an empty detail.

## 1.28.1 (2026-12-14)

**Fixed (Windows):** Grok now shows the plan, weekly window, extra spending and prepaid balance separately. The overview explains when a limit is not offered or a forecast needs more readings.

## 1.28.0 (2026-12-14)

**Added (Windows, macOS):** Claude seats now track both weekly limits — all models and Fable (`limits[]` `weekly_scoped` in the macOS widget as well as Windows collectors). In the normal overview and taskbar pill, each Claude account shows whichever weekly limit is more used, tagging Fable clearly with a `Fable` badge when Fable leads (ties and unavailable Fable fall back to all models, and reset, pace and alerts follow the shown limit). In the extended detail view, Claude accounts always show both `Week · all models` and `Week · Fable` (or `Not available` when the provider does not report it, never `0%`).

**Improved (Windows):** the overview's Account column is sized to the longest account name (wrapping long sub-lines cleanly underneath) and gives the freed width to the remaining columns — Reset first — eliminating cramped spacing and detail-view clipping.

## 1.27.0 (2026-12-14)

**Changed (Windows):** every percentage in the taskbar pill, overview, seat detail, chart, tooltips and alerts now shows as a whole number (values under 99 never round up to 99; 100 shows as `100%`) except in `[99, 100)`, which truncates to 2 decimals (such as `99.37%`). The `≈` whole-percent marker is dropped wherever only whole numbers are shown; stored readings keep 2-decimal precision and `wholePercent` flags.

## 1.26.0 (2026-12-14)

**Added (Windows):** the overview ends with a new "Reset" column showing each account's redeemable on-demand weekly resets (`1` in green when available, `–` when none or unsupported by the vendor, `?` when unreadable), with expiration and source in the tooltip and seat detail view.

## 1.25.0 (2026-12-14)

**Changed (Windows):** every percentage and hourly rate in the taskbar pill, overview, seat detail, chart, tooltips and alerts now shows exactly 2 decimal places (such as `99.72%` and `2.52%/h`). Sources that only report whole-percent integers show a small `≈` marker with the tooltip "source reports whole percent".

## 1.24.0 (2026-12-14)

**Added (Windows):** Runs out and Before reset show when a weekly limit will run out at the last 2 hours’ pace and how early that is. Hover over either value or open the account to compare the 24-hour pace.

## 1.23.0 (2026-12-14)

**Added (Windows):** the overview has 2 new columns after Resets, "Last 6 h" and "Last 24 h": how much of each account's weekly limit was used in the last 6 and 24 hours ("12.4%"), each Antigravity pool with its own. A span that cannot be measured yet shows a dash whose tooltip says why, never 0.

## 1.22.0 (2026-12-13)

**Added (Windows):** Pantheon shows the weekly usage of Grok subscriptions listed in the seat registry.

**Fixed (Windows):** the widget and its installer no longer fail to start when a virus scanner or temp clean-up removes the freshly compiled helper file before Windows PowerShell loads it ("Could not find file ...\Temp\...\.dll"); they compile it again, up to 3 times.

## 1.21.0 (2026-12-12)

**Added (macOS, Linux):** the macOS menu-bar app and the GNOME extension check GitHub for a newer release every hour and install it, keeping your settings, as the Windows widget does. A copy installed before 1.21.0 gets the hourly check once its installer runs again.

**Fixed (Windows):** on the details card, a usage row's reset line ("Resets Mon 16:56 · in 1d 13h") wraps to a second line beside a long trend instead of being cut off.

## 1.20.0 (2026-12-11)

**Changed (Windows):** Pantheon now checks GitHub for a newer release every hour (was once a day at 00:00) and installs it, keeping your settings.

## 1.19.0 (2026-12-10)

**Fixed (Windows):** the taskbar pill shows both of an Antigravity seat's weekly pools side by side in its cell ("G 45%" for Gemini, "C 88%" for Claude and GPT, each with its own bar), as the overview does, instead of only the higher one.

## 1.18.0 (2026-12-10)

**Changed (Windows):** the taskbar pill shows each seat's full name ("HYPERION", "ATLAS") instead of a 2-letter abbreviation.

**Changed (Windows):** the taskbar pill is the System Stats pill's size: 34 DIP tall (was 35), an 8.6 DIP name over a 13 DIP percentage (were 11.5 and 18) and a 2.6 DIP bar (was 3), in cells 44 DIP wide that grow only to fit a longer name.

**Fixed (Windows):** Pantheon clears a weekly percentage after 7 days even when Olympus omits the reset time. The last reading time stays visible.

**Fixed (Windows):** on a 110 % display scale the pill's label, number and bar no longer overflow its rim.

**Fixed (Windows):** the uninstaller says that it deletes the saved Olympus and score tokens with the widget's folder.

**Improved (Windows):** when Olympus, the seat registry or the score service fails, the widget log records why (the HTTP status or the error type, never a token).

## 1.17.0 (2026-12-10)

**Added (Windows):** Pantheon's taskbar pill shows a small bar under each weekly share, filled to that share in its colour, and the overview has a Resets column with each seat's weekly reset time ("Fri 09:51"), which no longer repeats in the row's sub-line.

**Removed (Windows):** the separate Claude, Codex and Antigravity widgets. Pantheon shows every AI account in 1 pill and replaces them; the release zip now holds only Pantheon. An installed older widget keeps running until you remove it with its own uninstaller (`%LOCALAPPDATA%\ClaudeUsageWidget\uninstall.ps1`, and the same for `CodexUsageWidget` and `AntigravityUsageWidget`).

## 1.16.0 (2026-12-10)

**Fixed (Windows):** Pantheon's overview headers end exactly on their numbers' right edge, and on a wide monitor the Weekly, 5-hour and Score columns sit no more than 160 px from the account text or each other, the open arrow staying at the card's right edge.

## 1.15.0 (2026-12-10)

**Changed (Windows):** Pantheon restores the system stats widget's colour language on top of design passes 3 and 4: a 1.5 px rainbow rim on the pill and the card, each pill label in bold caps in its account's hue (its overview dot drawn in the same hue) over a 19.5 px weekly share in its level colour (green, amber, orange, red only at 100%), 5-hour and Score numbers in the level colours and score bands, and a 15 px footer; the overview keeps pass 4's full-width columns, and a seat whose pace is too fast or cutting close still shows at least amber on the pill.

**Changed (Windows):** Pantheon's overview fills the card's width on large screens (the account column fits its content, Weekly, 5-hour and Score share the rest in equal columns, no outer margin over 48 px); the taskbar pill shows a seat's weekly share in amber when its pace is too fast or cutting close, so pace risk shows without opening the card.

**Changed (Windows):** Pantheon's overview sizes its account column to the longest name and sub-line, keeps Weekly, 5-hour and Score in equal columns, and the overview now grows to fill the screen's height; every row's rule runs straight to both ends and the footer sits right under the last row; pill labels grow with even spacing.

**Fixed (Windows):** a roster of 1 seat says "1 seat" in Pantheon's title chip, a score part that lost 0.05 points reads "Full points" instead of "−0 pts", and the pace breakdown on every card says "1 point" instead of "1 points".

## 1.14.0 (2026-12-09)

**Changed (Windows):** Pantheon takes the system stats widget's look: a gradient capsule and card with a thin rainbow rim, each account in its own hue, a bold weekly share that leads each pill cell, and a 4-column overview (Account, Weekly, 5-hour, Score) that fills the card edge to edge and whose rows fold the machine, pace, reset and last read into 1 sub-line.

**Changed (Windows):** Pantheon's overview spreads Weekly, 5-hour and Score across the row beside a fixed account column and fills down to the footer; red now means only a reached limit (pace words amber or muted, scores green from 80, amber from 50, muted below); brighter sub-lines and column headers; pill labels are muted with a hue dot over level-coloured numbers, with HW-style hairlines between cells.

## 1.13.0 (2026-12-09)

**Fixed (Windows):** when Olympus refuses Pantheon's token, the card says so and offers *Add Olympus token*, instead of blaming the connection.

**Fixed (Windows):** run-out, reset and *Next try at* times in the pace lines, alerts and status use 24-hour time and English day names on every Windows time format, like the rest of the card.

**Added (Windows):** Pantheon's overview has a Score column with each AI seat's 0–100 score for today from Company Dashboard, and a seat's detail lists the 6 parts with the points each lost; the pill still shows weekly usage only.

**Changed (Windows):** Pantheon sorts accounts on the pill by weekly usage, highest first, with ties by name and unknown readings last.

**Added (Windows):** Pantheon can save its live taskbar pill and full overview as PNGs with `-Snapshot <folder>`.

**Fixed (Windows):** Daily release registration skips installer logs, retries temporary I/O failures and reports the failing line if registration fails.

**Added (Windows):** Pantheon brings every registered AI seat into one taskbar widget, with per-seat alerts, quota history and a last-read time for unavailable readings.

**Changed (Windows):** Pantheon's taskbar pill shows weekly usage for every account, using the higher weekly percentage for Antigravity's 2 pools.

**Changed (Windows):** Pantheon's overview and seat detail fill the screen above the taskbar and show level-coloured percentages without usage bars.

**Fixed (Windows):** Pantheon uses each account's newest readable quota across its collectors and shows the reading's age when a collector stops reporting.

## 1.12.0 (2026-12-07)

- **Changed (Windows):** an old reading no longer passes for a current one: the pill's short line says how old it is ("old · 3h 0m ago"), in the warning colour.
**Changed (Windows):** the card says its verdict ("On pace", "Too fast") in a coloured capsule beside the share used; section headers are plain labels over a hairline; the weekly chart labels 25/50/75% and marks now; the pill's small line is 11 DIP (was 10).

**Fixed (Windows):** with Antigravity closed, the Antigravity widget called every port an earlier Antigravity session had used, so a refresh took 15 to 18 s on a PC with 8 old sessions and could say "returned HTTP 404" when another program had taken a port; it now skips sessions whose language server is gone, without a call ([#389](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/389)).

- Website and macOS guide: they now name the Antigravity widget (title, intro, install steps, the Mac FAQ and the trademark line).

**Changed (Windows):** the details card fills the whole screen above the taskbar (was 80% × 80%), with text and spacing 10% larger, so it reads more easily and the chart and limit rows get more room.

**Added (Windows, macOS, Linux):** the menu ends with "by Solarity AI · solarityai.com", which opens the Solarity AI™ website; the macOS app's `--version` prints the same line and its About shows the copyright ([#333](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/333)).

**Fixed (Windows):** after a weekly reset with no Claude use since, the widget showed no week or last week's share; the empty week now reads 0% used, "Resets after first use", and goes into the history ([#338](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/338)).

**Fixed (macOS):** after a weekly reset with no Claude use since, the app kept showing last week's share; the empty week now reads 0% used, "resets after first use", and goes into the history ([#334](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/334)).

**Fixed (Linux):** the same empty-week fix for the GNOME extension.

**Fixed (macOS):** after the Mac's clock jumped back, the history and the pace stopped taking new readings until the clock caught up again; readings dated ahead are now dropped, as the Windows widgets already do ([#91](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/91)).

**Fixed (Linux):** the same clock fix for the GNOME extension's history.

**Fixed (macOS):** a usage request that never answered could hang the app's refreshes for good; each request now gives up after 30 s and retries as a network error.

**Changed (macOS):** a settings, history or alerts file that cannot be saved now leaves a line in `widget.log` instead of failing silently.

**Fixed (Windows):** a file write that fails part way (for example on a full disk) no longer leaves a `.tmp` file behind in the widget's data folder.

## 1.11.0 (2026-12-07)

**Changed (Windows):** the card opens only when you click a pill and closes when you click it again (or click anywhere outside); pointing at a pill no longer opens it, and an open card no longer closes by itself after 90 s.

## 1.10.0 (2026-12-05)

**Added (Windows):** each installer now turns on a daily release check. At 00:00 (or at the next sign-in or wake), the per-user task "Claude usage widget release update" (Codex, Antigravity: the same with their name) installs the newest GitHub release when it is newer than the installed one. It checks the zip against `SHA256SUMS.txt` first and never installs an older version. The uninstaller removes the task. The updater is `widget-release-update.ps1`, the same file in every Solarity widget repo.

**Changed (Windows):** the `Install … widget.cmd` launchers now exit with the installer's real result (0 = installed). A double-click still waits for a key press.

**Changed (Windows):** the top strip is now version 4: the CI pill sits at its left edge and stretches to fill the free space, while the usage pills keep their own size on the right.

**Added (Windows):** a pinned hover card now closes when you click anywhere outside the pills and the card, as the Machines widget's does.

**Fixed (Windows):** a screenshot also no longer hides the top strip, which took every pill on it away for 1–2 s (the strip is now version 3).

**Fixed (Windows):** taking a screenshot (Win+Shift+S or Print Screen) no longer hides the pills for 1–2 s: the Snipping Tool overlay is no longer mistaken for a full-screen app.

**Fixed (Windows):** when the hover card is too tall (for example with alerts snoozed on a 1536 × 960 laptop), the pace breakdown now drops its footnote and last rows one at a time instead of disappearing whole.

**Fixed (Windows):** a Codex reply with an out-of-range reset time no longer loses the whole reading; only that reset time is left out.

**Fixed (Windows):** the widgets start again after the 80% card change (the first card layout got no work area, so the card was 0 wide and the widget stopped before its first log line), and an error during start-up is now written to `widget.log` as a `fatal:` line instead of leaving it empty.

**Changed (Windows):** on the top strip the strip's host now places every widget's pill in 1 fixed order (shared `WidgetStrip.cs` version 2), so the Claude, Codex and Antigravity pills no longer hop left and right or overlap when another window or pill changes; dragging a pill there changes the order instead of saving a position. On the taskbar the pills place themselves as before.

**Changed (Windows):** the hover card is exactly 80% of the screen wide and 80% tall (the full monitor, not the work area): 1229 × 768 DIP on a 1536 × 960 monitor, 2048 × 1152 on 2560 × 1440, whatever the content. The chart grows into the spare height, and in 2 columns the pace breakdown stays when only the chart's column is too tall (the chart shrinks instead). `--render` takes `--monitor <W>x<H>` (default 1536x960; the work area default is now 1536x872).

**Changed (Windows):** the hover card is 80% as wide as the work area of the monitor the pill is on (1229 DIP on a 1536 × 912 laptop work area, 2048 DIP on 2560 × 1392), with no 600 DIP minimum. The 2 pace boxes sit side by side only when each fits its label and status uncut (a column of at least 760 DIP), else one above the other. The GNOME and macOS cards are unchanged.

**Changed (Windows):** the pace breakdown has a blank line between every line, so each reads on its own.

**Fixed (Windows):** the big share-used number on the hover card (56 px) was blank in `--render` PNGs: WPF draws no text above 48 px in Display text mode there, so the number now uses Ideal text mode.

**Fixed:** no pink or rose colours: the dark "failed / limit reached" red is #F87171 (was the pink #FF8FA3), the red pace box tints are true red, and the GNOME palette drops #BE123C and #F43F5E for #B91C1C and #EF4444.

**Added (Windows):** `--render` lists in `card-sizes.txt` the pace breakdown's row count and row gap, and any text cut with an ellipsis.

## 1.9.0 (2026-11-28)

**Changed (Windows):** the hover card covers about half the screen. It is half as wide as the work area of the monitor the pill is on (at least 600 DIP, never wider than the work area), grows up to 90% of its height, and is sized again when it moves to a monitor with another scale. From 760 DIP wide (a 1536-DIP laptop screen) it has 2 columns: the share used, status, pace boxes and the pace breakdown on the left, the limits and the chart on the right. The GNOME and macOS cards are unchanged: they do not share the Windows card's layout.

**Changed (Windows):** larger type on the card (title 20 DIP, body at least 14.7 DIP, share used 56 DIP) and the 2 pace boxes, *Pace this week* and *Pace this 5-hour session*, side by side when their column is wide enough.

**Changed (Windows):** reset times read as the local day and time, "Resets Tue 23:15 · in 3d 4h", on every limit row and on the chart.

**Added (Windows):** every per-model limit has its own row with its change over the last 24 hours ("+11 pts in 24h"), and the rows sit 2 to a line when the column is wide enough.

**Changed (Windows):** the burn-up chart of the week is always on the card, sized to its column, at least 90 DIP tall, with a day name under each day, a tick at each midnight, and the reset marked by a line and a label above the chart. *Show details* now adds only the full pace breakdown, which a 2-column card always shows.

**Changed (Windows):** more colour within each widget's own accent: section headers (*Limits*, *This week*) on a band of the accent colour (a red accent's band is turned orange, never pink), a coloured chip with each limit's share used, and gradient bars in the level colour (green to teal, amber, orange or red). Text keeps at least 4.5:1 contrast in both themes.

**Added (Windows):** `--render` takes `--work-area <W>x<H>` (DIP) and `--scales <n>,<n>` (percent), and writes `card-sizes.txt` with each card's size and whether it was clipped.

**Added (repo):** `DESIGN.md`, the card's palette, accents, type sizes and layout rule.

## 1.8.0 (2026-11-28)

**Added (Windows):** `settings.json` reloads live. A hand edit applies at the next refresh (refresh interval, compact pill, every taskbar, position); an edit that can't be read keeps the last good settings and says why in the card until it is fixed.

**Added (Windows):** `--render <folder>` writes PNG renders of the pill and card for fixture readings in both themes, and `--probe [<file.json>]` runs the collector once and reports its diagnostics as JSON.

**Added (Windows):** installer rollback. An update keeps the installed version until the new widget has started; if the update fails part-way, or the new widget does not stay running, the installer puts the previous version back and restarts it.

**Added (repo):** `tools/privacy-check.sh`, run by `tools/verify.ps1`, fails when a tracked file holds a token, a Windows user folder or (with `AIW_PRIVATE_WORDS` set) a private machine or repo name.

**Added (Linux):** a GNOME Shell top-bar extension (GNOME 42–49, `linux/install.sh`) with weekly Claude, Codex and Antigravity usage, the macOS app's pace rows and alerts, and a details card per tool. The Antigravity path on Linux is unconfirmed.

## 1.7.0 (2026-11-26)

**Added (Windows):** an Antigravity widget, a third pill next to the Codex pill (or the Claude pill). It shows Antigravity's 2 separate allowances: the ring, the weekly bar and the 5-hour bar show the Gemini pool, and the card has 2 more rows for the Claude and GPT pool (*Claude and GPT · week*, *Claude and GPT · 5 hours*). It reads Antigravity's own local language server on `127.0.0.1`, so Antigravity must be running; while it is closed the card keeps the last reading, marked as not up to date, and says to open Antigravity. The local token is read per poll and never logged or cached. Install it with **Install Antigravity widget.cmd**. There is no macOS version.

## 1.6.0 (2026-11-25)

**Fixed (Windows):** the Claude pill showed *unavailable* whenever the usage service was rate limiting. Windows PowerShell could not read Claude Code's `.claude.json` when it held two project paths that differ only in case (for example `C:/Windows/System32` and `C:/Windows/system32`), so the collector never knew the account and never saved a reading; every poll during a rate limit then had nothing to show. It now reads such files and keeps the last reading.

**Changed (Windows):** with no reading yet, the pill says why and that it retries (*rate limited, retrying*, *sign in needed*, *offline, retrying*, *slow to answer, retrying*, *waiting for data*) instead of *unavailable*.

**Changed (Windows):** the pill now sits in a thin strip across the top of the main screen (40 DIP, 50 px at 125%), shared by every Solarity widget, instead of on the taskbar. Windows reserves the strip, so maximized windows start below it. Clicking the battery, Wi-Fi or volume icon opens Quick Settings, which lifts the taskbar above every always-on-top window for about 2 seconds; on the taskbar the pill was covered then. In the strip it stays visible. To put the pill back on the taskbar, set `HKCU\Software\Solarity\WidgetStrip` `Enabled` (DWORD) to 0.

## 1.5.5 (2026-11-20)

**Added (Windows):** a warning when Claude Code's saved sign-in on this PC belongs to a different account than the one Claude Code shows as signed in, for example after the desktop app switched to another account while the saved sign-in kept the old one. The widget then showed another person's usage with no sign of it. The card now says so under *Check this*, with the fix: *Sign in again* with your own account. The check calls the profile endpoint at most every 10 minutes, or right after the sign-in file changes, and stores only a yes/no.

## 1.5.4 (2026-11-20)

**Changed:** the card always shows both pace boxes. When no 5-hour session is running, *Pace this 5-hour session* now says *No session* with the share used, instead of disappearing. The Mac menu shows the same row.

## 1.5.3 (2026-11-20)

A deep QA pass ([#88](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/88)) fixed 23 bugs.

**Fixed:** after the PC clock jumped back, the collector waited out the jump before refreshing again, and the history and the week's chart stopped growing ([#90](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/90), [#91](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/91)).

**Fixed:** *Uninstall* left the collector running, which then created the widget's folder again ([#92](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/92)).

**Fixed (Codex):** with `auth.json` missing, unreadable or empty, the widget kept fresh readings from the Codex CLI instead of discarding them, and an empty `auth.json` gives a clear error ([#93](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/93), [#94](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/94)); a quoted or invalid `CODEX_HOME` now says the folder is missing ([#107](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/107)).

**Fixed:** the *Alerts* menu header and the test alert name thresholds by share used, like the alerts themselves ([#96](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/96)).

**Fixed:** "refreshing…" no longer shows on automatic refreshes after a manual one timed out ([#104](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/104)); collector warnings with non-ASCII text are no longer garbled in `widget.log` ([#105](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/105)); one out-of-range limit no longer hides the whole reading ([#106](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/106)).

**Fixed (macOS):** a long `Retry-After` from the usage service stopped refreshes for hours; the wait is now capped at 30 minutes ([#99](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/99)). The app started at login reads the same `CLAUDE_CONFIG_DIR` account as the installer ([#100](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/100)), and running `./macos/install.sh` again keeps *Start at login* off when you turned it off ([#111](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/111)).

**Docs and website:** the README in the release zip has working images and links ([#97](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/97)); the README lists every menu item ([#102](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/102)); the website's light-theme links pass contrast, it says the token (not "nothing") is never logged, and its menu image has the right size ([#98](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/98), [#101](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/101), [#103](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/103)).

**Develop:** `macos/test.sh` fails when a self-test fails ([#89](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/89)) and its redirect test can fail ([#110](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/110)); the Codex tests no longer start an installed Codex CLI ([#95](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/95)); the sync check catches letter-case drift ([#108](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/108)); the link checks cover links with `#` or `?` ([#109](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/109)).

## 1.5.2 (2026-11-18)

**Fixed:** clicking the taskbar no longer hides the Windows pills for up to 1.5 s. Windows raises the taskbar a moment after the click, so the pills now check again for 600 ms and move back on top only when a taskbar covers them; menus and pop-ups over a pill keep their place ([#82](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/82)).

## 1.5.1 (2026-11-18)

**Fixed:** sign-in errors told you to run `claude` in a terminal, which people who use only the desktop app can't do. They now say to right-click the widget and choose *Sign in again*, with the terminal as the fallback ([#71](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/71)).

**Fixed:** settings, history, cache and state files are now written to disk before they replace the old ones, so a power cut can't leave an empty file. A settings or history file that can't be read is kept as `<name>.corrupt` instead of being overwritten ([#75](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/75)).

**Changed:** when the collector can't save its cache or state, the widget's log now says so ([#74](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/74)).

**Develop:** `tests\run-tests.ps1 -Suite Claude|Codex` runs one suite ([#72](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/72)); the tests no longer use a Claude Code installed on the PC ([#70](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/70)) and 2 more of them run the real code ([#73](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/73)); CI runs PSScriptAnalyzer through `tools\lint.ps1` ([#76](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/76)).

The Mac app is unchanged apart from the version number.

## 1.5.0 (2026-11-18)

**New:** the hover card has a second pace box, *Pace this 5-hour session*, under *Pace this week*. Like the weekly box, it says *On pace*, *Cutting close*, *Too fast* or *Limit reached* and when the 5-hour session runs out at your current pace. The Mac menu shows the same row ([#67](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/67)).

## 1.4.3 (2026-11-18)

**Fixed (macOS):** `./macos/install.sh` stopped with "version…: unbound variable" in a normal Terminal window, so the Mac app could not be installed from one ([#65](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/65)).

**Fixed (macOS):** a usage reply with an out-of-range number, such as a reset date thousands of years away or a share of 1e30, stopped the menu-bar app. Such dates are now skipped, and such numbers show a dash and send no alert ([#61](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/61)).

**Fixed (macOS):** the app called itself version 1.0.0. It now has the same version as the Windows widgets, and the tests check that they stay the same ([#62](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/62)).

**Changed:** pull requests that change the Mac app now build and test it on a macOS runner ([#57](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/57)), and its weekly alert rule has its own tests ([#64](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/64)). The Mac guide has full install and update steps ([#60](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/60)). The website and the README point Mac users to it ([#58](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/58)), say "used" like the widgets ([#59](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/59)) and list the Mac develop commands ([#63](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/63)).

The Windows widgets are unchanged apart from the version number.

## 1.4.2 (2026-11-18)

**Fixed:** the pace lines on the card and the installer's check still said "% left"; they now say "% used" like the rest of the widget ([#54](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/54)).

## 1.4.1 (2026-11-18)

**Fixed:** on a PC with only the Claude desktop app, the Claude widget showed *sign in needed* every night and *Sign in again* said the command-line tool was not found. It now uses the Claude Code that the desktop app ships with, both to renew the sign-in and for *Sign in again* ([#52](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/52)).

## 1.4.0 (2026-11-17)

**Changed:** the pill, the card's big number and the alerts show the share **used**, not the share left: `31%` used instead of `69%` left. Alert thresholds are the same points, now named 50%, 75%, 90% and 95% used ([#48](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/48)).

**Changed:** the pill now names the limit it shows: `weekly 4d 11h` or `5-hour 1h 23m` instead of `4d 11h` or `session 1h 23m` ([#42](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/42)).

## 1.3.1 (2026-11-16)

Fixes from a QA bug hunt.

**Fixed:** a damaged `alerts.json` stopped the widget from starting. Bad entries are now skipped ([#29](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/29)).

**Fixed:** a reinstall turned *Start with Windows* back on after you had turned it off in the widget. A reinstall now keeps your choice; a first install still turns it on ([#30](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/30)).

**Fixed:** on battery power, the uninstaller's run outside an app sandbox never started and gave up after 90 seconds ([#31](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/31)).

**Fixed:** a pill could sit partly or fully off screen after a monitor or resolution change. It is now kept inside its monitor ([#32](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/32)).

**Fixed:** a `CLAUDE_CONFIG_DIR` with characters Windows does not allow in a path made the collector fail without a readable error. It now reports the folder as missing ([#33](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/33)).

**Fixed:** with no network, every refresh waited for the official CLI, which cannot reach the service either. Offline is now detected at once and the last reading is shown ([#34](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/34)).

**Fixed:** when a refresh failed or the CLI timed out, its child processes could keep running. The collectors, the widget and the watchdog now stop the whole process tree ([#35](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/35)).

**Fixed:** the same alert could show twice when the reported reset time moved across the half hour. Readings up to 30 minutes apart now count as the same window; your saved alerts stay valid ([#36](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/36)).

**Fixed:** if Windows took the mouse away during a drag (for example with Alt+Tab or a lock), the pill kept following the pointer. The drag now ends there and the position is saved ([#37](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/37)).

**Fixed:** when Windows could not list processes, the watchdog started a second widget. It now skips that check ([#38](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/38)).

**Fixed:** the collector reported `limit_reached` only for the weekly limit, not for a used-up 5-hour session ([#39](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/39)).

**Docs:** the installer and uninstaller help and the README now list everything they create and remove, including the watchdog, with correct example paths ([#40](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/40)).

## 1.3.0 (2026-11-16)

**Tighter limit first:** the pill and the card's headline now show whichever limit runs out first, the weekly one or the 5-hour session ([#22](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/22)).

**Narrower pill:** the product name now sits beside the percentage, and the second line shows only the reset time or status. The Claude pill is 132 instead of 155 pixels wide, the Codex pill 126 instead of 135 ([#25](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/25)).

**Fixed:** both pills sometimes vanished and came back ([#24](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/24)). Start, Search, Task View and Alt+Tab no longer count as a full-screen app; the pills hide only after a full-screen app stays in front for 2 checks in a row, and they come back on top as soon as another window takes focus.

## 1.2.0 (2026-11-16)

**Fixed:** a widget that Windows closed (for example as "not responding" after the PC woke from sleep) stayed gone until the next sign-in ([#23](https://github.com/Solarity-AI/ai-weekly-usage-widgets/issues/23)). The installer now adds a per-user watchdog task that, every 5 minutes, starts the widget if it is not running and replaces one whose window stopped updating. It never restarts a widget you closed with *Exit*, with *Start with Windows* off, or after uninstalling. Run the installer again to get it.

**Also fixed:** when the collector timed out, only the collector was stopped; the official CLI it started kept running. Now its whole process tree is stopped, and a child that holds the collector's output open no longer blocks every later refresh.

## 1.1.0 (2026-11-14)

**Easier install:** the downloads now include **Install Claude widget.cmd** and **Install Codex widget.cmd**. Unzip and double-click; no terminal needed. The terminal steps now also explain the Windows 10 way to open one.

**Fixed:** if Windows refused a notification (for example during Focus or Do not disturb), that alert was marked as shown and lost for the week. It now stays due and is retried after 15 minutes.

**Also:**
- A security policy with private vulnerability reporting.
- A bug report form that asks for the version shown in About.
- Dependabot for the workflow actions.
- `.editorconfig` that keeps scripts UTF-8 with BOM.
- Link checks for the website and README on every pull request.
- Search metadata and a faster first paint on the website.
- Badges in the README.

## 1.0.0 (2026-11-14)

The first public release of the Claude and Codex usage taskbar widgets.

**Download** `ai-usage-taskbar-widgets.zip` (both widgets), or `claude-usage-widget.zip` / `codex-usage-widget.zip` for just one. Unzip, open the folder in Terminal, and run:

```bash
powershell -NoProfile -ExecutionPolicy Bypass -File .\claude-usage-widget\install.ps1
```

**What's in it**
- **Taskbar pill:** a ring with the share of the weekly allowance left and the time until the weekly reset, or today's budget. Its edge turns orange or red when little is left.
- **Hover card:** the share left; a *Pace this week* box (*On pace*, *Cutting close* or *Too fast*) with the time the allowance runs out at your current rate; a bar for every limit (weekly, 5-hour session, per-model) with its reset time; credits and extra usage.
- **Alerts:** at 25% and 10% left, at the limit, and when you are on track to run out before the reset. They can be snoozed for an hour, until morning or until the weekly reset.
- **Right-click menu:**
  - Refresh now, Open usage page, Sign in again (through the official CLI)
  - Alert thresholds and snooze
  - What the pill shows, refresh interval, compact pill, details (a burn-up chart and the full pace breakdown)
  - Every taskbar, Start with Windows, Uninstall, About
- **Fallback sources:** Claude Code's own `/usage` when the Claude usage service is rate limited or down. The Codex CLI when the Codex sign-in is rejected.
- **Windows integration:** light and dark themes, per-monitor DPI, and the pills hide while a full-screen app is in front.
- **Installer:** one command per widget, no admin rights. It starts with Windows and also works from sandboxed app terminals.
