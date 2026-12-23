# What is proven

Each claim of the README and the website, with its proof. The tests are in [`tests/`](../tests) and run with `tools/verify.ps1`; [GitHub Actions](https://github.com/Solarity-AI/pantheon-ai-weekly-usage-widgets/actions/workflows/ci.yml) runs them on Windows for each pull request.

| Claim | Proof | State |
| --- | --- | --- |
| 1 pill shows Claude, Codex, Antigravity and Grok accounts, highest weekly use first, unknown readings last | `test-pantheon.ps1`: "sort by weekly share, including a true zero ahead of unavailable seats", "the newest Grok reading carries the provider window, plan, spending cap and separate prepaid credit" | proven |
| Accounts with the same use keep their order | `test-pantheon-pill.ps1`: "unchanged readings keep their order when collection order reverses" | proven |
| Antigravity shows both of its weekly pools | `test-pantheon.ps1`: "both pools retain independent limits when Olympus omits window ids"; `test-pantheon-pill.ps1`: "each pool keeps its own pace cue and old-reading mark" | proven |
| The forecast follows the recent speed of an account | `test-widget-core.ps1`: "pace: forecast follows recent rate (out in 40 h)"; `test-pantheon-view.ps1`: "every forecast cell matches its seat, hover detail and warning colour" | proven |
| A row warns when an account is too fast | `test-pantheon-pill.ps1`: "a seat marked Too fast on the overview is never green on the pill and says so" | proven |
| Alerts at 75% and 90% weekly use, separate for each seat | `test-pantheon-alerts.ps1`: "each seat crossing a threshold at the same reset has its own alert without ≈ below 99", "the same readings do not alert twice" | proven |
| The score is green from 80, amber from 50 and plain text below | `test-pantheon-view.ps1`: "a 0% share and a missing one are muted; the score follows its 80/50 bands, never red" | proven |
| Light and dark themes with readable text | `test-pantheon-view.ps1`: "muted, neutral, ramp and pill label text reach WCAG AA on the card and the pill in both themes" | proven |
| The pill hides while a full-screen app is in front | `test-widget-core.ps1`: "full screen: a game, video or the lock screen still hides them" | proven |
| The saved token is not readable on the disk | `test-pantheon.ps1`: "user-scoped token round trips and can be replaced without exposing its value on disk", "the score token is stored apart from the Olympus token and encrypted" | proven |
| The Olympus token goes only to Olympus, the score token only to Company Dashboard | `test-pantheon.ps1`: "only the score token goes to the dashboard and only the Olympus token to Olympus" | proven |
| A snapshot writes exactly `pill.png` and `overview.png` | `test-pantheon.ps1`: "snapshot command exits successfully with exactly the two PNGs" | proven |
| 1 command draws the widget with sample readings | The step "1-command start" in the same workflow: exit code 0 and the line "36 images in dist/demo" | proven |

## Not proven yet

| Claim | What is missing | State |
| --- | --- | --- |
| An account runs out when the forecast says | A comparison of past forecasts with the real end of an allowance. The website calls it an estimate | not proven |
| The percentages equal the ones on each provider's own page | A side-by-side reading. The widget shows what Olympus stored | not proven |
| It works on Windows 10 | A recorded run there. The README and the website no longer promise it | not proven |
| How long the installation takes | A measured time, so the website no longer names 1 | not proven |
