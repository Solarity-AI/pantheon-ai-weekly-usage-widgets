# Pantheon AI Weekly Usage Widget, by Solarity AI™

Built and maintained by Solarity AI LLC (https://solarityai.com). © 2026 Solarity AI LLC. Free to use under the [Solarity AI Use License](LICENSE).

## Rules for AI agents

Verify: `powershell -NoProfile -ExecutionPolicy Bypass -File tools/verify.ps1` (what CI runs: `tests/run-tests.ps1`,
then the PSScriptAnalyzer gate `tools/lint.ps1`, then `sh tools/privacy-check.sh` (no tokens or user folders in tracked files; set `AIW_PRIVATE_WORDS="a|b"` to also scan for private names); prints 1 final PASS or FAIL line). It takes 4 to 6 minutes: give
the shell call a 10-minute timeout or run it in the background.

Pantheon: 1 Windows taskbar pill (PowerShell 5.1 + WPF) that shows the weekly usage of every Claude, Codex and
Antigravity seat, read from Olympus. The repo holds only this widget: the older single-account Claude, Codex and
Antigravity widgets were retired in favour of Pantheon. Their macOS (`macos/`) and GNOME (`linux/`) ports are
retired too and leave the repo in a follow-up pull request; don't change them, with 1 exception the owner approved on
2026-12-12 (#565): keep their hourly release check (`shared/widget-release-update.sh`, registered by `macos/install.sh`
and `linux/install.sh`) working, and the pull request that removes them runs `--unregister` from their uninstallers before deleting them.

## Commands

Run them from the repo root exactly as written: forward slashes work in Git Bash and in PowerShell (in Git Bash,
`tools\verify.ps1` loses its backslash and fails).

- `powershell -NoProfile -ExecutionPolicy Bypass -File tools/verify.ps1`: the verify command above. Lint needs
  `Install-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -Scope CurrentUser` once; without it lint is skipped with a
  warning locally (never in CI).
- `powershell -NoProfile -ExecutionPolicy Bypass -File tests/run-tests.ps1 -Suite Core` (or `-Suite Pantheon`; no
  `-Suite` runs both): `tools/sync.ps1 -Check`, link checks, the version and packaging check, the release updater test,
  then the simulated test suites (fixture readings and fake collectors, no network). Add `-Filter '<text>'` to run only
  checks whose name matches `<text>` (case-insensitive substring or wildcard) and skip the slow shared and unrelated
  subprocess blocks (for example, `tests/run-tests.ps1 -Suite Pantheon -Filter 'duplicate seat ids'`). An installed,
  running widget can stay open: the tests use their own app name, mutex and `LOCALAPPDATA`, so never stop or uninstall
  the user's widget.
- `powershell -NoProfile -ExecutionPolicy Bypass -File tools/sync.ps1`: regenerates the `WidgetStrip.cs` block in
  `pantheon-widget/pantheon-widget.ps1` and the copied release updater, and checks every script parses and has a BOM;
  add `-Check` to change nothing and only report.
- `powershell -NoProfile -ExecutionPolicy Bypass -File tools/lint.ps1`: the PSScriptAnalyzer gate alone.
- `powershell -NoProfile -ExecutionPolicy Bypass -File tools/package.ps1`: builds the release zip and checksum in
  `dist/` and checks the version against `CHANGELOG.md`.
- `sh tools/privacy-check.sh`: the privacy check alone (no tokens or user folders in tracked files).
- `powershell -NoProfile -ExecutionPolicy Bypass -File tests/widget-release-update-test.ps1 -Script shared/widget-release-update.ps1`:
  the release updater test alone (a fake release on disk, no network, no Task Scheduler change).
- See it: `powershell -NoProfile -STA -ExecutionPolicy Bypass -File pantheon-widget/pantheon-widget.ps1 --render <folder>`
  writes PNGs of the pill and the overview for fixture readings in both themes, plus `render.txt` and `card-sizes.txt`
  (any clipped card says `CLIPPED`); nothing is drawn on screen or written to the installed widget's folder. Add
  `--monitor 2560x1440 --work-area 2560x1352 --scales 100,150` for a large screen. Open the PNGs to check a visual change.
  Without a Windows PC: every CI run keeps its default-size render as the `render` download (`gh run download <run id> -n render`),
  and `gh workflow run render.yml --ref <branch>` renders at 360, 1536 and 2560 px wide (download `render-<run number>`).

## Which check

Smallest check per change (run each script with the `powershell -NoProfile -ExecutionPolicy Bypass -File` prefix above;
add `-Filter '<text>'` to `tests/run-tests.ps1` to run a single check in seconds while iterating):

- Any `.ps1` edit: `tools/sync.ps1 -Check` (3 s): parse errors, BOM, generated parts up to date.
- `shared/widget-release-update.ps1`: `tools/sync.ps1`, then `tests/widget-release-update-test.ps1 -Script shared/widget-release-update.ps1`.
- `shared/widget-release-update.sh`, `linux/install.sh` or `linux/uninstall.sh`: `sh linux/tests/widget-release-update-test.sh shared/widget-release-update.sh`,
  then `sh linux/tests/run-docker.sh` (Docker; the Linux CI job). `macos/` changes: `./macos/test.sh` on a Mac (the macOS CI job).
- `pantheon-widget/pantheon-widget.ps1`, `install.ps1`, `uninstall.ps1`, `watchdog.ps1` or `shared/WidgetStrip.cs`:
  `tools/sync.ps1`, then `tests/run-tests.ps1 -Suite Core` (about 3 min).
- `pantheon-widget/pantheon-usage.ps1`, `pantheon-view.ps1`, `pantheon-alerts.ps1` or `pantheon-credentials.ps1`:
  `tests/run-tests.ps1 -Suite Pantheon`.
- Before the pull request: `tools/verify.ps1` (4 to 6 min; lint alone is 0.5 to 1 min).

## Layout and rules

- Where things live in `pantheon-widget/pantheon-widget.ps1` (about 4,400 lines): it is split by banner lines
  `# ---------------------------------------------------------------- <section>`; list them with
  `git grep -n "^# ------" pantheon-widget/pantheon-widget.ps1`. Sections, in order: test modes, single instance / STA,
  constants (thresholds, colors), pure helpers (tested in isolation), logging / settings / history / alerts, Win32 /
  WPF setup, UI construction, placement, pills, data refresh, rendering, hover card, menu actions, test modes
  `--render` and `--probe`, main. Pantheon's own parts are the collector `pantheon-usage.ps1`, the credential store
  `pantheon-credentials.ps1`, the overview `pantheon-view.ps1` and the per-seat alerts `pantheon-alerts.ps1`.
- Folders: `pantheon-widget/` (the widget and its installer), `shared/` (files shared with the other Solarity widget
  repos), `tests/`, `tools/` (sync, lint, package, verify, privacy), `site/` (the website), `docs/` (screenshots and the
  docs index), `DESIGN.md` (colors and card rules).
- Tests: `tests/test-widget-core.ps1` covers the widget core (helpers, settings, history, alerts, layout, installer,
  watchdog, `--render`, `--probe`, start-up); `tests/test-pantheon*.ps1` cover Pantheon's collector, overview, pill and
  alerts. Each is `Check '<name>' (<condition>) '<detail>'`. Widget functions are loaded by name from the widget's
  syntax tree: add a new function's name to the `$want` list in `tests/test-widget-core.ps1` before calling it there.
- `shared/WidgetStrip.cs` is embedded in `pantheon-widget.ps1` between `# >>> WidgetStrip.cs` and
  `# <<< WidgetStrip.cs` by `tools/sync.ps1`: edit the `.cs` file, never that block. It is the same file as in
  the other Solarity taskbar widgets; change all copies together.
- `shared/widget-release-update.ps1` is the hourly release updater, the same file in every Solarity widget repo:
  `tools/sync.ps1` copies it byte for byte into `pantheon-widget/`, `install.ps1` runs its `-Register` after a good
  install and `uninstall.ps1` its `-Unregister`. Its test is `tests/widget-release-update-test.ps1` (run by
  `tests/run-tests.ps1`). Both stay pure ASCII without a BOM; change them in every repo together.
- `shared/widget-release-update.sh` is its macOS and Linux counterpart, the same file in every Solarity widget repo
  (LF, executable, pure ASCII): `macos/install.sh` and `linux/install.sh` run its `--register` as their last step (a
  failure is a warning, never a failed install) and the uninstallers its `--unregister`. Its test is
  `linux/tests/widget-release-update-test.sh` (`sh linux/tests/widget-release-update-test.sh shared/widget-release-update.sh`),
  run in Docker by `linux/tests/run-docker.sh` with `linux/tests/install-test.sh`; `macos/test.sh` checks the macOS
  register and uninstall steps. Installer tests set `SOLARITY_WIDGET_UPDATE_NO_TASK=1` and a temporary state folder,
  so no real systemd timer, crontab or LaunchAgent changes.
- Scripts stay compatible with Windows PowerShell 5.1 and are saved as UTF-8 with BOM (`.editorconfig`,
  `.gitattributes`); `sync.ps1 -Check` fails otherwise.
- A version bump changes `$script:Version` in `pantheon-widget/pantheon-widget.ps1` and a new top section in
  `CHANGELOG.md` together. The `release-version` project skill (`.claude/skills/release-version/`) lists every step.
- Each user-visible change adds 1 line under `## Unreleased` in `CHANGELOG.md`, in the form
  `**Fixed (Windows):** …` (or `Added`, `Changed`, `Removed`).
- Never paste tokens or Olympus and Company Dashboard credentials.
- Data pages: a page whose list or table can grow past about 20 items ships with every data operation that fits its data: search, filters, sorting, grouping, paging or "show more", a count ("12 of 340"), bulk actions and filter state kept in the address; check this whenever such a page is built or changed.

## Shipping

- 1 issue per piece of work, then a branch `feat/<issue>-<slug>` or `fix/<issue>-<slug>`.
- Commit subjects `feat: … (#<issue>)` or `fix: … (#<issue>)`; the pull request body says `Fixes #<issue>`.
- Squash merge once CI is green. Releases: merging a new numbered `CHANGELOG.md` heading to `main` makes the **Release** workflow publish it (a `v<version>` tag push also works).

## Work tracking

Every piece of this repo's work is a GitHub issue in this repo, and every issue lives in exactly 1 of its 2 projects; no other repo's work goes there.

- **[AI Usage Taskbar Widgets · Product](https://github.com/orgs/Solarity-AI/projects/83)**: Epic → Feature → User Story → Task or Bug. **[AI Usage Taskbar Widgets · Testing](https://github.com/orgs/Solarity-AI/projects/139)**: Test Plan → Test Suite → Test Case, and Test Plan → Test Run → Test Execution. Each project's README explains its fields and views.
- Type is the org issue type, and every title starts with it ("Bug - Login fails"; a job on Chariot adds it within 15 min). Priority, Severity, Effort, Start date and Target date are org issue fields; Status, Area, Worked by, Hours and Week are project fields.
- Code: `node ~/.local/bin/ai-ship.mjs` files the issue, branch and PR. Work outside the repo for this product (servers, cloud, configs) is still filed here as an issue and closed with what was done.
- Set Priority (Urgent, High, Medium, Low, Later) and a parent on every new issue; an issue with neither lands in the 📥 Inbox view.
