# Pantheon widget design

## Brief

- **Who:** a team lead or developer who shares Claude, Codex and Antigravity seats with weekly and 5-hour limits.
- **When:** at a glance on the taskbar many times a day; the card (a click on the pill) when deciding whether to start a big task.
- **Decision it helps make:** can I keep working at this pace, or will a limit run out before it resets?
- **Evidence they need:** the share of the week used, the pace of the week and of the 5-hour session, every limit
  (per-model ones too) with its reset time and its change over the last day, and the week so far as a chart.

## Direction: "Solarity widget family"

The pill and card share the Solarity taskbar widgets' look (CI, system stats, machines): a dark or light capsule on the
taskbar, a card that opens on a click (never on hover) and closes on the next click. Each widget keeps the family palette and adds only its own accent.

## Layout (Windows details card)

- **Size:** the whole screen above the taskbar: the card body is the work area of the monitor the pill is on (rcWork,
  physical pixels), so the taskbar and the pill stay visible for the click that closes it. Everything inside it is
  drawn 1.1× larger (a `LayoutTransform`; `Get-CardLayout` gives the width and height in zoomed DIP), so the text, rows
  and spacing read easily. The size is fixed: it does not shrink for short content or grow past it (1536 × 872 DIP on
  a 1536 × 960 monitor, 2560 × 1352 on 2560 × 1440). The column breakpoints below are in zoomed DIP. Sized again on every
  show and when the card moves to a monitor with another scale (`Get-CardLayout`). Its body is kept on the work area;
  its shadow margin may lie outside it.
- **Columns:** from 760 DIP wide, 2 columns 28 DIP apart: left the share used, status, the 2 pace boxes (side by side
  when the column is at least 760 DIP wide, so each box fits its label and status uncut; else one above the other) and
  the pace breakdown; right the limit rows and the burn-up chart. Narrower: 1 column, the pace breakdown only with
  *Show details*.
- **Pace breakdown:** a blank line (20 DIP, one line of its 15 DIP text) between every line, so each reads on its own.
- **Limit rows:** every limit is a row, never cut; 2 rows to a line when a column is at least 640 DIP wide.
- **No ellipsis:** at 1536 × 960 and 2560 × 1440 no text on the card is cut with "…" (`--render` lists any in
  `card-sizes.txt`).
- **Fit:** spare height goes to the chart, which grows until its column matches the other one and then fills the
  card; what is still left sits at the bottom. When the content is too tall, the pace breakdown goes first (in 2
  columns only when its own column is the taller one), then the chart shrinks (never below 90 DIP), then the chart
  goes; the verdict (share used, pace) always stays.
- Each section leads with its verdict (share used, *On pace*, the limit's share used), details after.

Pantheon’s Windows overview and seat detail fill the monitor’s work area above the taskbar. The overview is a list of
seats, highest weekly usage first, with 10 columns. Account, Weekly, Resets, Last 6 h and Last 24 h
come first, followed by Runs out (2 h), Before reset, 5-hour (or Session when a seat uses another session duration), Score and Reset credits.

The account column fits the longest account name (plus its 10 DIP dot and 18 screen pixels of room) and wraps long sub-lines cleanly underneath without truncation, freeing width for the remaining columns — giving Reset credits priority room first. Each value column fits
its widest value or header (Reset credits keeps a 54 DIP minimum box), with both aligned on the right. The columns share the remaining space evenly
between the value blocks, up to 160 screen pixels between neighbours. The arrow uses any space left over
and ends at the right edge. The rows’ rules fill the card from edge to edge with at most 48 screen pixels
of outer margin (about 22 on both sides from the card’s padding and hairline). The title row and footer share the list's edges. From a 760 DIP
card the overview grows with the screen until its rows (about 64 DIP each) fill the card's height, from 1× up to 2.4×
(`Get-PantheonScale`), lowered only when the columns' content would not fit the width: about 1.0× on a 1536 × 960
laptop and 1.6× on a 2560 × 1440 monitor. Each row is at least 52 DIP; the
rows share the list’s height (up to 92 DIP each). Every row, the last one too, ends in the same 1 DIP rule that runs
straight to both ends (square row corners, so the rule does not bend or thin at its ends), and the footer sits right
under the last rule with no second hairline and no empty band. A row holds a 10 DIP dot in the account’s hue, the
account name and a muted sub-line: the machine, the pace word and "read 3m ago" ("no fresh reading since Sat 18:27 · week reset Sat 18:34 · <cause>" when
the reading is old or its week reset since and it is stale: the row never disappears, for any account or reading shape, and the cause is Olympus’s own plus the error a collector sent with an unreadable reading). A seat detail without a current share lists `Weekly limit` as `Not available` with the same words. For Claude accounts, the normal overview and taskbar pill show whichever of the two weekly limits (all models vs Fable) is more used, marking Fable with a `Fable` tag beside the percentage when Fable leads (ties and unavailable Fable fall back to all models, and reset, pace and alerts follow the shown limit); the extended detail view always shows both `Week · all models` and `Week · Fable` (`Not available` when absent, never `0%`). Resets is the seat's weekly reset in the PC's local time, "Fri 09:51" (16 DIP semibold, neutral
text, with “Waiting” when unknown or already passed), each pool of a shared seat with its own; it is
said once, so the sub-line no longer repeats it. Last 6 h and Last 24 h say how much of the seat's weekly limit was
used in the last 6 and 24 hours, as whole numbers except in `[99, 100)` where 2 truncated decimals are shown ("99.37%"), as Olympus works them out from its
history of readings, each pool of a shared seat with its own. They are amounts, not how full the limit is, so they are
16 DIP bold in the neutral text colour, never a level colour; a 0% is muted like the other quiet zeros. A span Olympus cannot measure shows “No history”. An old reading shows “Stale”. The tooltip gives the reason.

Runs out shows the PC’s local time at the last 2 hours’ pace. A time on a different day includes its weekday.
Before reset shows the days and hours between that time and the weekly reset. A positive lead uses the existing amber
warning colour. Both cells use 16 DIP semibold, with muted text for a missing value. A short sample carries a tilde.
Hovering over either value or opening the seat shows the hourly pace and the forecast at the 24-hour pace.
Reset is the last column: the number of redeemable on-demand weekly resets (`1` in 16 DIP bold green when available),
a muted en-dash (`–`) when the account has none left, “not offered” when the provider has no such feature, or a muted `?`
when it cannot be read, with expiration and provenance source in the tooltip and seat detail view.
Grok subscription details occupy a single wrapping line below the row. The line gives the plan, actual weekly duration, extra spend and cap. Seat details show the prepaid balance separately. A missing session says “not offered” only when the reading confirms it.
In narrow details, the weekly chart and limits come before the score breakdown so the forecast stays beside its evidence.

The shares and the score are bold; the weekly share (19 DIP) leads
the 5-hour share and the score (16 DIP). There is no hero block and no progress bar; the title row holds the logo dot, the title and the
"8 seats · 9 limits" chip; the logo dot's centre sits on the rows' dot column, the title starts where the account names start, the chip ends where the rows' rules end, and the footer starts at the dot column. The seat detail keeps a centred
reading area of at most 1,600 DIP at 1×. Below 760 DIP, or when the measured columns would exceed the card at normal type size, each name and weekly share
occupies 1 line. The forecast, recent use, reset, 5-hour share and score use labelled values underneath, each wrapping
as a unit. The sub-line breaks before the reading’s age and the list scrolls.

- **Level colours (#457):** every share is in the level ramp: green up to 50% used, amber above 50%, orange above 75%
  and red only at 100%, when the limit is reached (`Get-PantheonLevel`, `Get-PantheonLevelBrush`); a 0% share and no
  reading are muted. Red means 1 thing only, a reached limit: no other value, hue or rim stop is red. The score follows
  its bands: green from 80, amber from 50, neutral text below, never red (`Get-PantheonScoreLevel`). The pace word is
  amber for "Too fast" and "Cutting close", red only for "Limit reached", and muted otherwise, at the sub-line's regular
  weight (`Get-PantheonPaceBrush`, `Test-PantheonPaceRisk`). The same ramp colours the pill, the overview and the seat
  detail.

The taskbar pill shows each account’s weekly percentage, in descending weekly usage order, with ties by account name and
unknowns last; over each number, the seat's full name as Olympus gives it (never an abbreviation; a name the registry
repeats is numbered, "VEGA 2") in bold caps in the account’s hue, the same hue as its dot in the overview (on the
light theme the label is that hue darkened by half, as on the HW pill), so a dot always matches its label. The numbers follow the level colours above, plus 1 pace
cue: a seat whose pace word on the overview is amber ("Too fast", "Cutting close") shows its share at least in amber, even
while the ramp would say green, so pace risk shows without opening the card; a share already amber or orange keeps its
colour, old readings (`*`) never get the cue, and red stays for 100% only. The overview and the pill read the pace from 1
helper (`Get-PantheonPace`), so they never disagree. An Antigravity seat shows both of its quota pools in its 1 cell:
the seat's name over 2 side-by-side columns, Gemini then Claude and GPT, each a share with a short pool tag in the
label's muted 8.6 DIP bold ("G 45%", "C 88%") over its own bar, with its own level colour, pace cue, `*` and dash;
the seat is placed by its higher pool, and the full pool names are in the tooltip and on the overview. This adds about
30 DIP to the pill; a cell per pool with its full name would add about 170, and 2 rows would not fit the 31 DIP inside
the rim. Token setup uses a narrower card sized to its instructions.

### Pantheon (Windows): the system stats widget’s look

Pantheon takes the HW widget’s (system stats) frame, type, rim and hues (#457), set at runtime in
`pantheon-widget/pantheon-view.ps1` (`Get-PantheonFrame`, `$script:PantheonHues`, `$script:PantheonRim`); the other
widgets keep the frame above. Owner decision: Pantheon keeps these colours (the rainbow rim, a hue per account, the
level ramp); a design pass never turns them neutral or grey, even for a "colour only for meaning" rule.

| Token | Dark | Light |
| --- | --- | --- |
| Pill capsule | #2A2A40 → #18182A, full capsule (radius 17) | #FFFFFF → #EEF1F8 |
| Card | #26263B → #15151F vertical, radius 16, padding 20, the family shadow | #FFFFFF → #F3F5FB |
| Rim (pill and card) | 1.5 DIP, left to right #22D3EE · #38BDF8 · #2DD4BF · #34D399 · #A3E635 · #FACC15 · #FB923C | same |
| Logo dot | 14 DIP, #22D3EE → #34D399 | same |
| Row rule / pill hairline | #FFFFFF at 10% / 30% | #111827 at 12% / 25% |
| Account hues (dots, pill labels) | #38BDF8 · #2DD4BF · #A3E635 · #A5B4FC · #A78BFA · #22D3EE · #FBBF24 · #FB923C | dots the same; labels the same hue darkened by half |
| Neutral text (names, title, a score below 50) | #F8FAFC | #111827 |
| Green (share up to 50%, score 80+) | #34D399 | #047857 |
| Amber (share above 50%, score 50–79, pace word) | #FBBF24 | #8A5A00 |
| Orange (share above 75%) | #FB923C | #B34D00 (hue 26°, so it never reads as the red) |
| Red (a reached limit only) | #F87171 | #B91C1C |
| Muted text (sub-line, column headers, chip, arrows, footer, 0% and dashes) | #A5ABC3 | #5B6478 |

- **Hues:** HW’s metric hues (CPU sky, memory teal, GPU lime, network indigo, disk amber and orange) plus its Pinned
  violet and rim cyan, so up to 8 seats never share one. The cool ones come first and amber and orange last, so a warm
  dot appears only from the 7th seat. Each account keeps 1 hue, given round the 8 hues in seat ID order (the order the
  pill labels are made in), so it does not change when usage reorders the list, and both pools of a shared seat share
  it. No pink or magenta (a test checks every hue and rim stop).
- **Contrast:** every text colour, each pill label hue included, reaches 4.5:1 on the card and the pill in both themes
  (`tests/test-pantheon-view.ps1`).
- **Type (DIP, before the overview’s scale):** title 20 bold; column headers 12 semibold caps, muted; account 16 bold;
  sub-line 14.7 (14 narrow); weekly 19 bold; resets 16 semibold, neutral; Last 6 h and Last 24 h 16 bold, neutral; Runs out and Before reset 16 semibold (14 narrow); 5-hour and Score 16 bold; Reset 16 bold (green when available, muted for `–`/`?`); arrow 24; footer
  15 muted. Pill (the System Stats pill's sizes, `Painter.Pill` in system-stats-widget's `Render.cs`): 34 DIP tall,
  8 DIP side padding; label 8.6 bold caps in the account’s hue (9.4 DIP line), weekly share 13 bold in its level colour
  (15 DIP line, 1.5 DIP into the label's line), bar 2.6 DIP; Segoe UI Variable Display, else Segoe UI.
- **Pill cells (owner request, #505):** a hue label over the number over a small bar, as on the HW pill
  (`New-PantheonPillBar`). The bar spans the cell's width less HW's 8 DIP inset on each side, 2.6 DIP tall with
  fully rounded ends, filled from the left to the weekly share (0–100%), never narrower than it is tall,
  on HW's track (#FFFFFF at 14% dark, #111827 at 18% light). The fill is a gradient within the number's own colour (the
  level ramp and the pace cue: an amber number has an amber bar), from 65% to full opacity; an old reading (`*`) has a
  muted fill and no reading is the track alone. The 9.4, 15 and 2.6 DIP lines (the share 1.5 DIP into the label's
  line, the bar 0.4 DIP under the share, as HW draws them) fit the 31 DIP inside the 34 DIP pill's rim, centred and
  lifted 0.35 DIP to HW's place; the label is drawn 1.4 DIP higher (WPF sets small caps lower in their line than
  GDI+), so the caps, digits and bar sit within 1 px of HW's at 100 % and 150 %. A cell is at least HW's 44 DIP (38 compact) and grows only to fit its full name, with
  5 DIP on both sides of the text so a name never touches a hairline; a 1 DIP hairline 15 DIP tall, inset from the rim
  as on the HW pill, sits between cells. The pill shows the weekly share only. An Antigravity seat's 2 pool columns
share its cell, inset so each pool's bar sits 8 DIP from the cell's outer edge and 6 DIP from the other pool's bar.
- **No progress bars** in the overview or seat detail limits (owner rule): the HW card’s bars are not copied.

## Tokens

Colours are roles in `$script:Themes` in `pantheon-widget\pantheon-widget.ps1`.

| Role | Dark | Light |
| --- | --- | --- |
| Card background | #2A2A40 → #18182A | #FFFFFF → #EEF1F8 |
| Text / sub text | #F8FAFC / #A5ABC3 | #111827 / #5B6478 |
| OK (plenty left, on pace) | #34D399 | #047857 (chip text) |
| Warning (cutting close) | #FBBF24 | #92400E |
| Low | #FB923C | #9A3412 |
| Failed, limit reached | #F87171 | #B91C1C |

| Widget | Accent | Used for |
| --- | --- | --- |
| Pantheon | #55B9C9 | section headers, links, reset marker (card mark uses the `#22D3EE → #34D399` gradient) |

- **Accent as text:** section titles use the accent mixed toward white (dark) or black (light) until it reaches 5:1
  against the card (`Get-AccentText`); a test checks accents reach 4.5:1 on both themes.
- **Section headers (Windows):** a plain sentence-case label in the accent text (4.5:1 or more) over a 1-DIP hairline,
  no band, so the numbers under it lead (`Set-SectionHeader`). The text's contrast is still
  computed against the old band colour (`Get-HeaderTint`), which keeps it at 4.5:1 or more on the card too.
- **Chart scale (Windows):** "100%" at the top left and 25/50/75% over their gridlines; a dotted line marks now.
- **Chart reset label:** above the plot, right-aligned over the reset line, never on the lines.
- **Limit chips:** each limit's share used sits in a full-capsule chip tinted with its level colour (no progress bars in Pantheon's overview or seat detail).
- **Never pink or magenta** (no #F472B6, #F43F5E, rose or fuchsia), and no purple-to-blue gradients.
- **Type:** Segoe UI Variable / Segoe UI. Card title 20 DIP bold; detail share used 56 DIP (34 DIP narrow); limit labels 16 DIP; body text at least
  14 DIP (14.7 DIP desktop); section titles 14.7 DIP semibold, sentence case. Pill: label 8.6 DIP bold caps, weekly share 13 DIP bold.
- **Shape:** card radius 16, padding 20 (16 × 14 narrow), a soft shadow; pace boxes and the chart frame radius 8, section headers 6, chips a full capsule.
- **Contrast:** text at least 4.5:1 in both themes.
- **Motion:** none.
