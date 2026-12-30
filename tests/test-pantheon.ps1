# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
param([string]$Dir, [string]$Root, [string]$Filter = '')
$ErrorActionPreference = 'Stop'
$checks = New-Object System.Collections.ArrayList
$filterPattern = if ([string]::IsNullOrWhiteSpace($Filter)) { '' } elseif ($Filter -match '[*?]') { $Filter } else { "*$Filter*" }
function Test-FilterMatch([string]$Name) { return (-not $filterPattern) -or ($Name -ilike $filterPattern) }
function Test-FilterMatchesAny([string[]]$Names) { if (-not $filterPattern) { return $true }; foreach ($n in $Names) { if ($n -ilike $filterPattern) { return $true } }; return $false }
function Check($name, [bool]$ok, $detail) {
    if (-not (Test-FilterMatch $name)) { return }
    [void]$checks.Add([pscustomobject]@{ Name=$name; OK=$ok; Detail="$detail" })
}
[void][IO.Directory]::CreateDirectory($Root)
. (Join-Path $Dir 'pantheon-usage.ps1')

$now = 1900000000L
function At($offset) { [DateTimeOffset]::FromUnixTimeSeconds($now + $offset).ToString('o') }
$registry = ConvertFrom-Json '{"accounts":[
  {"id":"alpha","label":"Alpha","machines":["station"],"olympusCollectors":{"quotas":"station-a"},"provider":"anthropic"},
  {"id":"beta","label":"Beta","machines":["station"],"olympusCollectors":{"quotas":"station-a"},"provider":"openai"},
  {"id":"dual","label":"Dual","machines":["station","east"],"olympusCollectors":{"quotas":"other"},"provider":"google"},
  {"id":"new","label":"New seat","machines":["east"],"olympusCollectors":{"quotas":null},"provider":"anthropic"}]}'
$machines = ConvertFrom-Json '{"machines":[{"id":"station","name":"Test station","olympusCollector":"station-current","formerCollectorNames":["station-old"]}]}'
$seats = @(ConvertFrom-PantheonRegistry $registry $machines)
Check 'live registry joins machine labels and supports a new seat without a collector' ($seats.Count -eq 4 -and $seats[2].machine -eq 'Test station, east' -and $seats[3].id -eq 'new') $seats.Count
$invalid = $false
try { $null = ConvertFrom-PantheonRegistry @{accounts=@($registry.accounts[0], $registry.accounts[0])} $null } catch { $invalid = $true }
Check 'duplicate seat ids cannot alias histories and alerts' $invalid $invalid
$partialRegistry = ConvertFrom-Json '{"accounts":[
  {"id":"omitted","label":"Omitted","machines":["station"],"provider":"anthropic"},
  {"id":"null-obj","label":"Null collectors","machines":["station"],"olympusCollectors":null,"provider":"openai"},
  {"id":"null-other","label":"Null other names","machines":["station"],"olympusCollectors":{"quotas":"station-a","otherNames":null},"provider":"google"}]}'
$partialSeats = @()
$partialErr = ''
try { $partialSeats = @(ConvertFrom-PantheonRegistry $partialRegistry $machines) } catch { $partialErr = $_.Exception.Message }
Check 'a seat without olympusCollectors or with null otherNames loads instead of failing the whole registry' (
    -not $partialErr -and $partialSeats.Count -eq 3 -and
    $partialSeats[0].collectors.Count -eq 0 -and $partialSeats[1].collectors.Count -eq 0 -and
    ($partialSeats[2].collectors -join ',') -eq 'station-a') "$partialErr ($($partialSeats.Count))"

# Olympus renames a quotas collector (Zeus Team -> Zeus) and names each reading's AI account (owner, 2026-12-12).
$renameRegistry = ConvertFrom-Json '{"accounts":[
  {"id":"team","label":"Zeus","machines":["station"],"olympusCollectors":{"quotas":"Zeus","otherNames":{"quotas":["Zeus Team"]}},"provider":"anthropic"},
  {"id":"own","label":"Sol","machines":["station"],"olympusCollectors":{"quotas":"Sol"},"provider":"anthropic"}]}'
$renameSeats = @(ConvertFrom-PantheonRegistry $renameRegistry $machines)
$teamOld = [pscustomobject]@{collector='Zeus Team';tool='claude';errorCode=$null}
$named = [pscustomobject]@{collector='Ancile';tool='claude';account='Sol';errorCode=$null}
$byRename = Get-PantheonSeatReadings $renameSeats @($teamOld, $named)
Check 'a renamed quotas collector still reads its seat by its other name' ($byRename['team'].Count -eq 1 -and $byRename['team'][0].collector -eq 'Zeus Team') $byRename['team'].Count
Check 'a reading Olympus names an account goes to the seat of that name, whichever collector read it' ($byRename['own'].Count -eq 1 -and $byRename['own'][0].collector -eq 'Ancile') $byRename['own'].Count
$dupLabelRegistry = ConvertFrom-Json '{"accounts":[
  {"id":"zeus-a","label":"Zeus","machines":["station"],"olympusCollectors":{"quotas":"station-a"},"provider":"anthropic"},
  {"id":"zeus-b","label":"Zeus","machines":["east"],"olympusCollectors":{"quotas":"station-b"},"provider":"anthropic"},
  {"id":"beta","label":"Beta","machines":["station"],"olympusCollectors":{"quotas":"station-a"},"provider":"openai"}]}'
$dupLabelSeats = @(ConvertFrom-PantheonRegistry $dupLabelRegistry $machines)
$dupReadings = @(
    [pscustomobject]@{collector='station-a';tool='claude';account='Zeus';errorCode=$null},
    [pscustomobject]@{collector='station-b';tool='claude';account='Zeus';errorCode=$null},
    [pscustomobject]@{collector='station-a';tool='claude';account='Hermes';errorCode=$null},
    [pscustomobject]@{collector='station-a';tool='codex';account='Beta';errorCode=$null},
    [pscustomobject]@{collector='station-a';tool='codex';account='Hermes';errorCode=$null}
)
$byDup = Get-PantheonSeatReadings $dupLabelSeats $dupReadings
Check 'same-tool seats sharing a label still match by collector when Olympus names the account' (
    $byDup['zeus-a'].Count -eq 1 -and $byDup['zeus-a'][0].collector -eq 'station-a' -and
    $byDup['zeus-b'].Count -eq 1 -and $byDup['zeus-b'][0].collector -eq 'station-b') "a=$($byDup['zeus-a'].Count) b=$($byDup['zeus-b'].Count)"
Check 'a reading named for an unlisted account is skipped instead of matching a single-seat or shared-machine seat' (
    $byDup['beta'].Count -eq 1 -and $byDup['beta'][0].account -eq 'Beta' -and
    $byDup['zeus-a'].Count -eq 1 -and $byDup['zeus-a'][0].account -eq 'Zeus') "beta=$($byDup['beta'].Count) za=$($byDup['zeus-a'].Count)"
$oldNamed = [pscustomobject]@{collector='Ancile';tool='claude';account='Zeus Team';errorCode=$null}
$byOldNamed = Get-PantheonSeatReadings $renameSeats @($oldNamed)
Check 'a reading naming a seat by its former quotas name still matches that seat' (
    $byOldNamed['team'].Count -eq 1 -and $byOldNamed['team'][0].collector -eq 'Ancile') $byOldNamed['team'].Count

function Window($name,$kind,$used) {
    [pscustomobject]@{name=$name;kind=$kind;usedPercent=$used;resetsAt=(At 7200)}
}
function Reading($collector,$tool,$age,$windows,$errorCode) {
    [pscustomobject]@{collector=$collector;tool=$tool;observedAt=(At (-$age));receivedAt=(At (-$age));windows=$windows;errorCode=$errorCode}
}
$grokRegistry = @{accounts=@(@{id='grok'; label='Kronos'; provider='xai'; machines=@('station','east');
    olympusCollectors=@{quotas='station-current'}})}
$grokSeat = @(ConvertFrom-PantheonRegistry $grokRegistry $machines)
$grokReadings = @(
    Reading 'station-current' 'grok' 60 @((Window 'Week' 'weekly' 29)) $null
    Reading 'east' 'grok' 15 @((Window 'Week' 'weekly' 34)) $null
    Reading 'east' 'codex' 1 @((Window 'Week' 'weekly' 80)) $null
)
$grokReadings[1].windows[0] | Add-Member -NotePropertyName windowSeconds -NotePropertyValue 604800
$grokReadings[1] | Add-Member -NotePropertyName subscription -NotePropertyValue ([pscustomobject]@{
    plan='Example plan'; sessionOffered=$false; extraUsedCents=$null; extraCapCents=500; capSource='owner'; prepaidCents=250
})
$grokRows = @(Get-PantheonRows $grokSeat $grokReadings @() $now $false)
Check 'Kronos shows the latest Grok week across machines as one seat' ($grokRows.Count -eq 1 -and
    $grokRows[0].name -eq 'Kronos' -and $grokRows[0].weekly -eq 34 -and $null -eq $grokRows[0].fiveHour) $grokRows.Count
$grok = $grokRows[0]
Check 'the newest Grok reading carries the provider window, plan, spending cap and separate prepaid credit' (
    $grok.weeklySeconds -eq 604800 -and $grok.tool -eq 'grok' -and $grok.subscription.plan -eq 'Example plan' -and
    $grok.subscription.sessionOffered -eq $false -and $null -eq $grok.subscription.extraUsedCents -and
    $grok.subscription.extraCapCents -eq 500 -and $grok.subscription.capSource -eq 'owner' -and
    $grok.subscription.prepaidCents -eq 250) $grok.subscription.plan
# The widget and collector exchange JSON across processes. In Windows PowerShell a value
# that compares equal to $null can still turn into an empty object during serialization.
$grokWire = (ConvertTo-Json -InputObject @{seats=$grokRows} -Depth 9 -Compress) | ConvertFrom-Json
Check 'an absent spend survives the actual collector JSON boundary as null' (
    $null -eq $grokWire.seats[0].subscription.extraUsedCents -and $grokWire.seats[0].subscription.extraCapCents -eq 500 -and
    $null -eq $grokWire.seats[0].sessionSeconds -and $grokWire.seats[0].subscription.sessionOffered -eq $false) ''
$grokSaved = Get-PantheonRows $grokSeat @() $grokWire.seats $now $true
Check 'the cached Grok measurement keeps its age and subscription details' (
    $grokSaved.stale -and $grokSaved.lastRead -eq $grok.lastRead -and $grokSaved.weeklySeconds -eq 604800 -and
    $grokSaved.subscription.plan -eq 'Example plan' -and $null -eq $grokSaved.subscription.extraUsedCents) $grokSaved.lastRead
$grokReadings[1].subscription.extraUsedCents = 0
$grokReadings[1].subscription.extraCapCents = 450
$grokReadings[1].subscription.capSource = 'provider'
$grokReadings[1].subscription.sessionOffered = $true
$grokReadings[1].windows += Window 'Session' 'session' 0
$grokReadings[1].windows[1] | Add-Member -NotePropertyName windowSeconds -NotePropertyValue 14400
$zeroGrok = Get-PantheonRows $grokSeat $grokReadings @() $now $false
Check 'a provider can report real zero spend, a real session and the actual duration independently' (
    $null -ne $zeroGrok.subscription.extraUsedCents -and $zeroGrok.subscription.extraUsedCents -eq 0 -and
    $zeroGrok.subscription.extraCapCents -eq 450 -and $zeroGrok.subscription.capSource -eq 'provider' -and
    $null -ne $zeroGrok.fiveHour -and $zeroGrok.fiveHour -eq 0 -and $zeroGrok.sessionSeconds -eq 14400) $zeroGrok.sessionSeconds
$invalidCents = ConvertFrom-PantheonSubscription ([pscustomobject]@{extraUsedCents=-1;extraCapCents='0';prepaidCents=2.5})
Check 'missing or malformed currency values stay unknown' (
    $null -eq $invalidCents.extraUsedCents -and $null -eq $invalidCents.extraCapCents -and $null -eq $invalidCents.prepaidCents) ''
$emptyPlan = (ConvertTo-Json -InputObject $invalidCents -Depth 9 -Compress) | ConvertFrom-Json
Check 'all unavailable subscription fields remain null after writing the cache' (
    $null -eq $emptyPlan.plan -and $null -eq $emptyPlan.capSource -and $null -eq $emptyPlan.sessionOffered -and
    $null -eq $emptyPlan.extraUsedCents -and $null -eq $emptyPlan.extraCapCents -and $null -eq $emptyPlan.prepaidCents) ''
$missingGrok = Get-PantheonRows $grokSeat @() @() $now $false
Check 'a Grok seat without a weekly reading stays unknown' ($missingGrok.stale -and $null -eq $missingGrok.weekly) $missingGrok.weekly

$readings = @(
    Reading 'STATION-A' 'claude' 1800 @((Window 'Sonnet' 'weekly' 100),(Window 'Week' 'weekly' 0),(Window 'Session' 'session' 0)) $null
    Reading 'station-a' 'codex' 60 @((Window 'Week' 'weekly' 76),(Window 'Session' 'session' 33)) $null
    Reading 'other' 'antigravity' 10 @((Window 'Claude and GPT · week' 'weekly' 81),(Window 'Gemini · week' 'weekly' 24),(Window 'Claude and GPT · 5 hours' 'session' 5)) $null
)
$rows = @(Get-PantheonRows $seats $readings @() $now $false)
Check 'sort by weekly share, including a true zero ahead of unavailable seats' (($rows.id -join ',') -eq 'dual:claude-gpt,beta,dual:gemini,alpha,new') ($rows.id -join ',')
Check 'detail retains model-specific windows separately from pooled rows' ($rows[3].scoped.Count -eq 1 -and $rows[3].scoped[0].name -eq 'Sonnet' -and $rows[3].scoped[0].used -eq 100 -and $rows[0].scoped.Count -eq 0) $rows[3].scoped.Count
Check 'provider and collector identify the seat even when two share a collector' ($rows[1].weekly -eq 76 -and $rows[3].weekly -eq 0) $rows[1].weekly
Check 'both pools retain independent limits when Olympus omits window ids' ($rows[0].seatId -eq $rows[2].seatId -and $rows[0].fiveHour -eq 5 -and $null -eq $rows[2].fiveHour) $rows[0].id
Check 'exactly 30 minutes is fresh, and missing usage stays null' (-not $rows[3].stale -and $rows[4].stale -and $null -eq $rows[4].weekly) $rows[3].lastRead
# Recent use (the overview's "Last 6 h" and "Last 24 h" columns): for each weekly limit Olympus sends the points used
# in each span, or null with a note that says why.
function RecentWindow($name, $used, $h6, $h24, $note24) {
    $w = Window $name 'weekly' $used
    $w | Add-Member -NotePropertyMembers @{usedLast6h=$h6; usedLast24h=$h24; usedLast6hNote=$null; usedLast24hNote=$note24} -PassThru
}
$shortHistory = 'Readings for this limit start less than 24 h ago, so the use over 24 h is unknown.'
$recentReadings = @(
    Reading 'station-a' 'claude' 30 @((RecentWindow 'Week' 40 2.44 12.4 $null),(Window 'Session' 'session' 9)) $null
    Reading 'station-a' 'codex' 30 @((RecentWindow 'Week' 55 0 $null $shortHistory)) $null
    Reading 'other' 'antigravity' 30 @((RecentWindow 'Gemini · week' 24 1.5 6 $null),(RecentWindow 'Claude and GPT · week' 81 7.3 30.1 $null)) $null
)
$recent = @(Get-PantheonRows $seats $recentReadings @() $now $false)
$recentAlpha = $recent | Where-Object id -eq 'alpha'
$recentBeta = $recent | Where-Object id -eq 'beta'
Check 'a row carries the last 6 and 24 hours of its weekly limit, to 2 decimals' (
    $recentAlpha.last6h -eq 2.44 -and $recentAlpha.last24h -eq 12.4 -and $recentAlpha.last6hNote -eq '' -and $recentAlpha.last24hNote -eq '') "$($recentAlpha.last6h) / $($recentAlpha.last24h)"
Check 'wholePercent is inferred for whole-only sources and preserved when Olympus sends it' (
    $recentBeta.weeklyWhole -and -not ($recent | Where-Object id -eq 'dual:gemini').weeklyWhole -and
    -not (Get-PantheonWholePercent ([pscustomobject]@{ wholePercent = $false }) 'claude' 100) -and
    (Get-PantheonWholePercent ([pscustomobject]@{ wholePercent = $true }) 'codex' 100) -and
    -not (Get-PantheonWholePercent $null 'claude' 99.72)) "$($recentBeta.weeklyWhole)"
Check 'a true 0 stays 0, and a span Olympus could not measure stays unknown with its reason, never 0' (
    $null -ne $recentBeta.last6h -and $recentBeta.last6h -eq 0 -and $null -eq $recentBeta.last24h -and $recentBeta.last24hNote -eq $shortHistory) "$($recentBeta.last6h) / $($recentBeta.last24h) / $($recentBeta.last24hNote)"
$recentGemini = $recent | Where-Object id -eq 'dual:gemini'
$recentClaude = $recent | Where-Object id -eq 'dual:claude-gpt'
Check 'each Antigravity pool carries its own recent use' (
    $recentGemini.last6h -eq 1.5 -and $recentGemini.last24h -eq 6 -and $recentClaude.last6h -eq 7.3 -and $recentClaude.last24h -eq 30.1) "$($recentGemini.last6h),$($recentGemini.last24h) / $($recentClaude.last6h),$($recentClaude.last24h)"
Check 'a reading without recent use leaves both spans unknown and says so' (
    -not $rows[1].stale -and $null -eq $rows[1].last6h -and $null -eq $rows[1].last24h -and
    $rows[1].last6hNote -eq 'Olympus sent no value for this span.' -and $rows[1].last24hNote -eq $rows[1].last6hNote) $rows[1].last6hNote
# Claude weekly Fable limit selection: higher used % wins in normal view; ties and unavailable Fable fall back to all models.
function FableWindow($used, $resetOffset, $h6, $h24, $p2) {
    $w = [pscustomobject]@{ id='scoped:seven_day_fable'; name='Fable'; kind='weekly'; usedPercent=$used; resetsAt=(At $resetOffset); wholePercent=$false
        usedLast6h=$h6; usedLast24h=$h24; usedLast6hNote=$null; usedLast24hNote=$null; pace2h=$p2; pace2hPartial=$false; pace24h=0.5 }
    return $w
}
$fableWinsAll = @(
    Reading 'station-a' 'claude' 20 @(
        (RecentWindow 'Week' 3.4 0.5 2.0 $null),
        (FableWindow 6.7 14400 2.1 5.4 1.8),
        (Window 'Session' 'session' 11)) $null
)
$fableMore = @(Get-PantheonRows $seats $fableWinsAll @() $now $false) | Where-Object id -eq 'alpha'
Check 'Claude Fable more used -> activeLimit is fable, and weekly/reset/6h/24h/pace follow Fable while keeping both limits' (
    $fableMore.activeLimit -eq 'fable' -and $fableMore.weekly -eq 6.7 -and $fableMore.reset -eq ($now + 14400) -and
    $fableMore.last6h -eq 2.1 -and $fableMore.last24h -eq 5.4 -and $fableMore.pace2h -eq 1.8 -and
    $fableMore.weeklyAll.used -eq 3.4 -and $fableMore.weeklyFable.used -eq 6.7 -and $fableMore.scoped.Count -eq 0) "$($fableMore.activeLimit)/$($fableMore.weekly)"

$allMoreReadings = @(
    Reading 'station-a' 'claude' 20 @(
        (RecentWindow 'Week' 59.6 6.2 21.0 $null),
        (FableWindow 18.8 14400 1.0 4.0 0.4)) $null
)
$allMore = @(Get-PantheonRows $seats $allMoreReadings @() $now $false) | Where-Object id -eq 'alpha'
Check 'Claude all models more used -> activeLimit is all while keeping weeklyFable for extended view' (
    $allMore.activeLimit -eq 'all' -and $allMore.weekly -eq 59.6 -and $allMore.reset -eq ($now + 7200) -and
    $allMore.weeklyAll.used -eq 59.6 -and $allMore.weeklyFable.used -eq 18.8) "$($allMore.activeLimit)/$($allMore.weekly)"

$tieReadings = @(
    Reading 'station-a' 'claude' 20 @(
        (RecentWindow 'Week' 27.0 2.0 8.0 $null),
        (FableWindow 27.0 14400 3.0 9.0 1.2)) $null
)
$tieRow = @(Get-PantheonRows $seats $tieReadings @() $now $false) | Where-Object id -eq 'alpha'
Check 'Claude tie between all models and Fable -> shows all models' (
    $tieRow.activeLimit -eq 'all' -and $tieRow.weekly -eq 27.0 -and $tieRow.reset -eq ($now + 7200)) "$($tieRow.activeLimit)/$($tieRow.reset)"

$noFableReadings = @(
    Reading 'station-a' 'claude' 20 @((RecentWindow 'Week' 14.5 1.1 3.3 $null)) $null
)
$noFable = @(Get-PantheonRows $seats $noFableReadings @() $now $false) | Where-Object id -eq 'alpha'
Check 'Claude without Fable -> shows all models and leaves weeklyFable null, never 0' (
    $noFable.activeLimit -eq 'all' -and $noFable.weekly -eq 14.5 -and $null -eq $noFable.weeklyFable -and $noFable.history -is [array]) "$($noFable.activeLimit)/$($noFable.weeklyFable)"
$fablePoll1 = @(Reading 'station-a' 'claude' 120 @((Window 'Week' 'weekly' 30), (FableWindow 80 90000 2 5 1)) $null)
$fablePoll1[0].windows[0].resetsAt = At 86400
$fableRow1 = @(Get-PantheonRows $seats $fablePoll1 @() $now $false)
$fablePoll2 = @(Reading 'station-a' 'claude' 60 @((Window 'Week' 'weekly' 35), (FableWindow 92 90000 3 6 1)) $null)
$fablePoll2[0].windows[0].resetsAt = $null; $fablePoll2[0].windows[1].resetsAt = $null
$fableRow2 = @(Get-PantheonRows $seats $fablePoll2 $fableRow1 $now $false)
$fablePoll3 = @(Reading 'station-a' 'claude' 10 @((Window 'Week' 'weekly' 40), (FableWindow 95 90000 4 7 1)) $null)
$fablePoll3[0].windows[0].resetsAt = At 86400
$fableRow3 = @(Get-PantheonRows $seats $fablePoll3 $fableRow2 $now $false)
$f2Alpha = $fableRow2 | Where-Object id -eq 'alpha'
$f3Alpha = $fableRow3 | Where-Object id -eq 'alpha'
Check 'Claude Fable keeps its prior future reset and burn-up history when Olympus omits resetsAt' (
    $f2Alpha.activeLimit -eq 'fable' -and $f2Alpha.reset -eq ($now + 90000) -and $f2Alpha.weeklyFable.reset -eq ($now + 90000) -and
    $f2Alpha.weeklyAll.reset -eq ($now + 86400) -and $f3Alpha.historyFable.Count -eq 3 -and $f3Alpha.historyAll.Count -eq 3) (
    "r2=$($f2Alpha.reset) fh=$($f3Alpha.historyFable.Count) ah=$($f3Alpha.historyAll.Count)")
$recentOffline = @(Get-PantheonRows $seats @() $recent $now $true)
Check 'a saved row has no recent use: both spans unknown with the reason' (
    @($recentOffline | Where-Object { $null -ne $_.last6h -or $null -ne $_.last24h -or $_.last6hNote -notlike 'No current reading*' -or $_.last24hNote -notlike 'No current reading*' }).Count -eq 0 -and
    ($recentOffline | Where-Object id -eq 'alpha').weekly -eq 40) $recentOffline.Count
Check 'a malformed recent-use value is unknown, a large one is kept to 2 decimals' (
    $null -eq (Get-PantheonRecentUse 'bad') -and $null -eq (Get-PantheonRecentUse $true) -and $null -eq (Get-PantheonRecentUse (-1)) -and
    $null -eq (Get-PantheonRecentUse $null) -and (Get-PantheonRecentUse 104.264) -eq 104.26) (Get-PantheonRecentUse 104.264)

# Redeemable on-demand weekly resets: propagate available count + expiry + source, unsupported for Antigravity/Grok, unreadable fallback.
$resetExp = At 864000
$resetCodex = Reading 'station-a' 'codex' 30 @((Window 'Week' 'weekly' 1)) $null
$resetCodex | Add-Member -NotePropertyName redeemableResets -NotePropertyValue ([pscustomobject]@{
    status='available'; count=1; expiresAt=$resetExp; source='Codex wham/rate-limit-reset-credits'
})
$resetClaude = Reading 'station-a' 'claude' 30 @((Window 'Week' 'weekly' 40)) $null
$resetClaude | Add-Member -NotePropertyName redeemableResets -NotePropertyValue ([pscustomobject]@{
    status='available'; count=0; expiresAt=$null; source='Claude api/oauth/usage (cedar_ember)'
})
$resetRows = @(Get-PantheonRows $seats @($resetCodex, $resetClaude) @() $now $false)
$resetBeta = $resetRows | Where-Object id -eq 'beta'
$resetAlpha = $resetRows | Where-Object id -eq 'alpha'
$resetDual = $resetRows | Where-Object id -eq 'dual:gemini'
$resetNew = $resetRows | Where-Object id -eq 'new'
Check 'redeemable resets propagate count, expiry, source, unsupported vendor and unreadable defaults' (
    $resetBeta.redeemableResets.status -eq 'available' -and $resetBeta.redeemableResets.count -eq 1 -and
    $resetBeta.redeemableResets.expiresAt -eq ($now + 864000) -and $resetBeta.redeemableResets.source -eq 'Codex wham/rate-limit-reset-credits' -and
    $resetAlpha.redeemableResets.status -eq 'available' -and $resetAlpha.redeemableResets.count -eq 0 -and
    $resetDual.redeemableResets.status -eq 'unsupported' -and $resetDual.redeemableResets.count -eq 0 -and
    $resetNew.redeemableResets.status -eq 'unreadable' -and $null -eq $resetNew.redeemableResets.count) ($resetBeta.redeemableResets.status)
# The forecast uses the rate from the same weekly pool as the displayed share. Older servers send none.
$recentReadings[2].windows[0] | Add-Member -NotePropertyMembers @{pace2h=0; pace2hPartial=$true; pace24h=$null}
$recentReadings[2].windows[1] | Add-Member -NotePropertyMembers @{pace2h=0.0048; pace2hPartial=$false; pace24h=1.25}
$rates = @(Get-PantheonRows $seats $recentReadings @() $now $false)
$firstPool = $rates | Where-Object id -eq 'dual:gemini'
$secondPool = $rates | Where-Object id -eq 'dual:claude-gpt'
Check 'each weekly pool has its own hourly rates, including a measured zero and subdecimal use' (
    $null -ne $firstPool.pace2h -and $firstPool.pace2h -eq 0 -and $firstPool.pace2hPartial -and $null -eq $firstPool.pace24h -and
    $secondPool.pace2h -eq 0.0048 -and -not $secondPool.pace2hPartial -and $secondPool.pace24h -eq 1.25) $secondPool.pace2h
$offlineRates = @(Get-PantheonRows $seats @() $rates ($now + 1) $true)
Check 'saved rows and older servers have no hourly rates' (
    $null -eq $recentAlpha.pace2h -and $null -eq $recentAlpha.pace24h -and
    @($offlineRates | Where-Object { $null -ne $_.pace2h -or $null -ne $_.pace24h -or $_.pace2hPartial }).Count -eq 0) $offlineRates.Count
Check 'bad rates never turn into a claim the limit will last' (
    @('0', $false, -1, [double]::NaN, [double]::PositiveInfinity | Where-Object { $null -ne (Get-PantheonRate $_) }).Count -eq 0) ''
$oldRows = @(Get-PantheonRows $seats $readings $rows ($now + 1) $false)
$old = $oldRows | Where-Object id -eq 'alpha'
Check 'an older readable share retains its real age without current limits' ($old.stale -and $old.scoped.Count -eq 0 -and $old.lastRead -eq $now-1800 -and $old.weekly -eq 0) $old.lastRead
# A failed push can retain valid-looking numbers. A newer push for the other pool
# must not displace the most recent actual observation of this one.
$closed = Reading 'other' 'antigravity' 1 @((Window 'Gemini · week' 'weekly' 100)) 'antigravity_closed'
$alternate = Reading 'station-a' 'antigravity' 300 @((Window 'Gemini · week' 'weekly' 13),(Window 'Claude and GPT · week' 'weekly' 37)) $null
$gemini = Reading 'relay' 'antigravity' 8 @((Window 'Gemini · week' 'weekly' 0),(Window 'Gemini · 5 hours' 'session' 14)) $null
$expiredPush = Reading 'second-relay' 'antigravity' 2 @((Window 'Claude and GPT · week' 'weekly' 0)) $null
$expiredPush.windows[0].resetsAt = At (-1)
$invalidPush = Reading 'relay' 'antigravity' 3 @((Window 'Gemini · week' 'weekly' 'bad')) $null
$newPoolRows = @(Get-PantheonRows $seats @($closed,$gemini,$expiredPush,$invalidPush,$alternate) @() $now $false)
$g = $newPoolRows | Where-Object id -eq 'dual:gemini'
$c = $newPoolRows | Where-Object id -eq 'dual:claude-gpt'
Check 'newest readable weekly observation per pool wins across all collectors' ($g.weekly -eq 0 -and $g.fiveHour -eq 14 -and $g.lastRead -eq $now-8 -and $c.weekly -eq 37 -and $c.lastRead -eq $now-300) "$($g.weekly),$($c.weekly)"
$cacheNewer = @(Get-PantheonRows $seats @($alternate) $newPoolRows $now $false | Where-Object id -eq 'dual:gemini')[0]
Check 'an older live result never replaces a later cached observation' ($cacheNewer.weekly -eq 0 -and $cacheNewer.stale -and $cacheNewer.lastRead -eq $g.lastRead) $cacheNewer.weekly

$aliasReading = Reading 'station-old' 'claude' 30 @((Window 'Week' 'weekly' 42)) $null
$aliasReading.observedAt = [DateTimeOffset]::Parse($aliasReading.observedAt).ToOffset([TimeSpan]::FromHours(-8)).ToString('o')
$foreign = Reading 'elsewhere' 'claude' 1 @((Window 'Week' 'weekly' 99)) $null
$aliasRows = @(Get-PantheonRows $seats @($readings[0],$aliasReading,$foreign) @() $now $false)
$aliasSeat = $aliasRows | Where-Object id -eq 'alpha'
$noMatch = $aliasRows | Where-Object id -eq 'new'
Check 'machine aliases compete by observation instant without mixing accounts using the same tool' ($aliasSeat.weekly -eq 42 -and $aliasSeat.lastRead -eq $now-30 -and $null -eq $noMatch.weekly) $aliasSeat.weekly
$readings[2].errorCode = 'provider_closed'
$errors = @(Get-PantheonRows $seats $readings $rows $now $false | Where-Object seatId -eq 'dual')
Check 'errors preserve both prior percentages and timestamps as last known' ($errors.Count -eq 2 -and ($errors.weekly -join ',') -eq '81,24' -and @($errors | Where-Object { -not $_.stale -or $_.lastRead -ne $now-10 -or $null -ne $_.fiveHour }).Count -eq 0) $errors.Count
$closedOnly = @(Get-PantheonRows $seats @($closed) @() $now $false | Where-Object seatId -eq 'dual')
Check 'an error with numbers and no prior reading leaves both values and ages unknown' (@($closedOnly | Where-Object { $null -ne $_.weekly -or $null -ne $_.lastRead }).Count -eq 0) $closedOnly.Count
$offline = @(Get-PantheonRows $seats @() $rows $now $true)
$lost = $offline | Where-Object id -eq 'beta'
Check 'failed transport keeps prior last-read times and historical measurements' ($lost.stale -and $lost.weekly -eq 76 -and $lost.lastRead -eq $now-60 -and $lost.history.Count -eq 1) $lost.lastRead
$expired = @(Get-PantheonRows $seats @() $rows ($now + 7200) $true | Where-Object id -eq 'beta')[0]
Check 'at the reset an offline seat discards its previous week chart' ($expired.history.Count -eq 0 -and $expired.stale -and $null -eq $expired.weekly) $expired.history.Count
$undated = Reading 'station-a' 'codex' 604799 @((Window 'Week' 'weekly' 99)) $null
$undated.windows[0].resetsAt = $null
$lastWeek = Get-PantheonRows $seats @($undated) @() $now $false | Where-Object id -eq 'beta'
Check 'a saved weekly share without a reset is available just inside one week' ($lastWeek.stale -and $lastWeek.weekly -eq 99 -and $lastWeek.history.Count -eq 1) $lastWeek.weekly
$expiredSources = @{
    Olympus = Get-PantheonRows $seats @($undated) @() ($now+1) $false | Where-Object id -eq 'beta'
    Cache = Get-PantheonRows $seats @() @($lastWeek) ($now+1) $true | Where-Object id -eq 'beta'
}
foreach ($source in $expiredSources.Keys) {
    $row = $expiredSources[$source]
    Check "$source weekly share and chart expire at one week while the last read remains known" ($null -eq $row.weekly -and $row.history.Count -eq 0 -and $row.stale -and $row.lastRead -eq $now-604799) $row.lastRead
}
$undatedClaude = Reading 'station-a' 'claude' 604799 @((Window 'Week' 'weekly' 80), (FableWindow 85 14400 1 2 1)) $null
$undatedClaude.windows[0].resetsAt = $null; $undatedClaude.windows[1].resetsAt = $null
$lastWeekClaude = Get-PantheonRows $seats @($undatedClaude) @() $now $false | Where-Object id -eq 'alpha'
$expiredClaudeSources = @{
    Olympus = Get-PantheonRows $seats @($undatedClaude) @() ($now+1) $false | Where-Object id -eq 'alpha'
    Cache = Get-PantheonRows $seats @() @($lastWeekClaude) ($now+1) $true | Where-Object id -eq 'alpha'
}
foreach ($source in $expiredClaudeSources.Keys) {
    $row = $expiredClaudeSources[$source]
    Check "$source Claude weekly share and chart expire at one week while the last read remains known" (
        $null -eq $row.weekly -and $null -eq $row.weeklyAll -and $null -eq $row.weeklyFable -and
        $row.history -is [array] -and $row.history.Count -eq 0 -and $row.stale -and $row.lastRead -eq $now-604799) (
        "weekly=$($row.weekly) hist=$($row.history.Count)")
}
$t = $rows | Where-Object id -eq 'beta'
$next = @(Get-PantheonRows $seats $readings $rows $now $false | Where-Object id -eq 'beta')[0]
Check 'same reading is never appended twice to history' ($next.history.Count -eq 1 -and $next.history[0].t -eq $t.lastRead) $next.history.Count
$readings[1].observedAt = At 1
$readings[1].windows[0].resetsAt = At 7500
$t.history += [pscustomobject]@{t=($now + 7200 - 604800); p=1}
$drift = @(Get-PantheonRows $seats $readings $rows ($now+1) $false | Where-Object id -eq 'beta')[0]
Check 'five-minute reset drift keeps this week and prunes points before its revised start' ($drift.history.Count -eq 2 -and $drift.history[0].t -eq $t.lastRead -and $drift.history[1].t -eq $now+1) $drift.history.Count
$readings[1].windows[0].resetsAt = At 610000
$reset = @(Get-PantheonRows $seats $readings $rows ($now+1) $false | Where-Object id -eq 'beta')[0]
Check 'new weekly reset starts a separate burn-up chart' ($reset.history.Count -eq 1 -and $reset.history[0].t -eq $now+1) $reset.history.Count
$readings[1].windows[0].usedPercent = 'bad'
$bad = @(Get-PantheonRows $seats $readings @() $now $false | Where-Object id -eq 'beta')[0]
Check 'malformed percentage is unreadable' ($bad.stale -and $null -eq $bad.weekly) $bad.stale

$readings[1].observedAt = 'unreadable-time'
$readings[1].windows[0].usedPercent = 60
$badClock = @(Get-PantheonRows $seats $readings @() $now $false | Where-Object id -eq 'beta')[0]
Check 'a recent upload cannot turn an invalid observation timestamp into fresh usage' ($badClock.stale -and $null -eq $badClock.weekly) $badClock.stale
$locFolder = Join-Path $Root ('local-seats-' + [Guid]::NewGuid().ToString('n'))
[void][IO.Directory]::CreateDirectory($locFolder)
$savedRegDir = $env:PANTHEON_REGISTRY_DIR; $savedSeatsEnv = $env:PANTHEON_SEATS_FILE
try {
    $env:PANTHEON_REGISTRY_DIR = ''; $env:PANTHEON_SEATS_FILE = ''
    $locRes = & {
        $script:ghTried = 0
        function Get-Command([string]$Name, $ErrorAction) {
            if ($Name -eq 'gh.exe') { $script:ghTried++; throw 'gh not installed' }
            Microsoft.PowerShell.Core\Get-Command -Name $Name -ErrorAction $ErrorAction
        }
        [IO.File]::WriteAllText((Join-Path $locFolder 'seats.json'), '{"seats":[{"id":"alpha","name":"Alpha","tool":"claude","collector":"pc-1","collectors":["pc-old"],"machine":"Desk"},{"id":"kronos","label":"Kronos","provider":"xai","machines":["m1"]}],"machines":[{"id":"m1","name":"Lab","olympusCollector":"lab-box"}]}')
        $fromDefault = @(Get-PantheonRegistry $locFolder $true)
        [IO.File]::WriteAllText((Join-Path $locFolder 'solo.json'), '[{"id":"solo","name":"Solo","tool":"codex","collector":"laptop","machine":"Laptop"}]')
        Write-PantheonCache (Join-Path $locFolder 'settings.json') @{ seats_file = 'solo.json' }
        $fromSetting = @(Get-PantheonRegistry $locFolder $true)
        $combinedPath = Join-Path $locFolder 'combined.json'
        [IO.File]::WriteAllText($combinedPath, '{"accounts":[{"id":"team","label":"Team","provider":"google","machines":["m1"],"olympusCollectors":{"quotas":"q1"}}],"machines":[{"id":"m1","name":"Main","olympusCollector":"main-c"}]}')
        $env:PANTHEON_SEATS_FILE = $combinedPath
        $fromEnv = @(Get-PantheonRegistry $locFolder $true)
        $badDir = Join-Path $Root ('local-seats-bad-' + [Guid]::NewGuid().ToString('n'))
        [void][IO.Directory]::CreateDirectory($badDir)
        $badPath = Join-Path $badDir 'bad.json'
        [IO.File]::WriteAllText($badPath, '{"seats":[{"id":"dup","name":"A","tool":"claude"},{"id":"dup","name":"B","tool":"codex"}]}')
        $env:PANTHEON_SEATS_FILE = $badPath
        $dupErr = ''
        try { $null = Get-PantheonRegistry $badDir $true } catch { $dupErr = $_.Exception.Message }
        @{ def=$fromDefault; set=$fromSetting; env=$fromEnv; dupErr=$dupErr; ghTried=$script:ghTried }
    }
    Check 'local seats.json loads standalone seats without GitHub CLI' (
        $locRes.ghTried -eq 0 -and $locRes.def.Count -eq 2 -and $locRes.def[0].id -eq 'alpha' -and
        $locRes.def[0].tool -eq 'claude' -and ($locRes.def[0].collectors -join ',') -eq 'pc-1,pc-old' -and
        $locRes.def[0].machine -eq 'Desk' -and $locRes.def[1].tool -eq 'grok' -and
        $locRes.def[1].machine -eq 'Lab' -and ($locRes.def[1].machineCollectors -join ',') -eq 'lab-box') "gh=$($locRes.ghTried) n=$($locRes.def.Count)"
    Check 'seats_file in settings.json loads a 1-seat top-level JSON array and PANTHEON_SEATS_FILE loads accounts+machines' (
        $locRes.ghTried -eq 0 -and $locRes.set.Count -eq 1 -and $locRes.set[0].id -eq 'solo' -and $locRes.set[0].tool -eq 'codex' -and
        $locRes.env.Count -eq 1 -and $locRes.env[0].id -eq 'team' -and $locRes.env[0].tool -eq 'antigravity' -and $locRes.env[0].machine -eq 'Main') "set=$($locRes.set.Count) env=$($locRes.env.Count)"
    Check 'invalid or duplicate local seat list fails cleanly without falling through to GitHub CLI' (
        $locRes.ghTried -eq 0 -and $locRes.dupErr -match 'local seat list') "gh=$($locRes.ghTried) err=$($locRes.dupErr)"
} finally {
    $env:PANTHEON_REGISTRY_DIR = $savedRegDir
    $env:PANTHEON_SEATS_FILE = $savedSeatsEnv
}
$epDir = Join-Path $Root ('ep-' + [Guid]::NewGuid().ToString('n'))
[void][IO.Directory]::CreateDirectory($epDir)
$savedOlyEnv = $env:PANTHEON_OLYMPUS_URL; $savedDashEnv = $env:PANTHEON_DASHBOARD_URL
try {
    $env:PANTHEON_OLYMPUS_URL = ''; $env:PANTHEON_DASHBOARD_URL = ''
    $epDef = Get-PantheonEndpoints $epDir
    Check 'default endpoints match Solarity Olympus and Company Dashboard when unconfigured' (
        $epDef.olympus.ok -and $epDef.olympus.url -eq 'https://olympus-pantheon.up.railway.app/api/mcp' -and
        $epDef.dashboard.ok -and $epDef.dashboard.url -eq 'https://dashboard.solarityai.com/api/scores/today') "$($epDef.olympus.url) | $($epDef.dashboard.url)"
    Write-PantheonCache (Join-Path $epDir 'settings.json') @{
        olympus_url = ' https://usage.example.test/api/mcp '
        dashboard_url = 'http://127.0.0.1:8787/api/scores/today'
    }
    $epSet = Get-PantheonEndpoints $epDir
    Check 'settings.json configures custom HTTPS and loopback HTTP usage and dashboard addresses' (
        $epSet.olympus.ok -and $epSet.olympus.url -eq 'https://usage.example.test/api/mcp' -and
        $epSet.dashboard.ok -and $epSet.dashboard.url -eq 'http://127.0.0.1:8787/api/scores/today') "$($epSet.olympus.url) | $($epSet.dashboard.url)"
    $env:PANTHEON_OLYMPUS_URL = 'https://env.example.test/mcp'
    $env:PANTHEON_DASHBOARD_URL = 'https://env-dash.example.test/scores'
    $epEnv = Get-PantheonEndpoints $epDir
    Check 'PANTHEON_OLYMPUS_URL and PANTHEON_DASHBOARD_URL override settings.json' (
        $epEnv.olympus.ok -and $epEnv.olympus.url -eq 'https://env.example.test/mcp' -and
        $epEnv.dashboard.ok -and $epEnv.dashboard.url -eq 'https://env-dash.example.test/scores') "$($epEnv.olympus.url) | $($epEnv.dashboard.url)"
    $env:PANTHEON_OLYMPUS_URL = ''; $env:PANTHEON_DASHBOARD_URL = ''
    $badUrls = @('http://usage.example.test/api/mcp', 'https://user:pass@usage.example.test/mcp', 'file:///etc/hosts', 'not a url', 'https://usage.example.test/has space')
    $allRejected = @($badUrls | Where-Object { (Resolve-PantheonEndpointUrl $_ $script:DefaultOlympusUrl 'olympus_url').ok }).Count -eq 0
    Write-PantheonCache (Join-Path $epDir 'settings.json') @{ olympus_url = 123; dashboard_url = 'http://remote.example.test/scores' }
    $epBad = Get-PantheonEndpoints $epDir
    Check 'remote HTTP, embedded credentials, non-string or malformed endpoint addresses fail closed without falling back' (
        $allRejected -and -not $epBad.olympus.ok -and $null -eq $epBad.olympus.url -and
        -not $epBad.dashboard.ok -and $null -eq $epBad.dashboard.url) "$($epBad.olympus.error) | $($epBad.dashboard.error)"
    [IO.File]::WriteAllText((Join-Path $epDir 'settings.json'), '{"olympus_url":[],"dashboard_url":{}}')
    $epArrObj = Get-PantheonEndpoints $epDir
    Check 'empty array or object endpoint values in settings.json fail closed instead of falling back to Solarity defaults' (
        -not $epArrObj.olympus.ok -and $null -eq $epArrObj.olympus.url -and
        -not $epArrObj.dashboard.ok -and $null -eq $epArrObj.dashboard.url) "$($epArrObj.olympus.url) | $($epArrObj.dashboard.url)"
    [IO.File]::WriteAllText((Join-Path $epDir 'settings.json'), '{"olympus_url":"https://internal.example.test/api/mcp"')
    $epCorrupt = Get-PantheonEndpoints $epDir
    $env:PANTHEON_OLYMPUS_URL = 'https://env-override.example.test/api/mcp'
    $epCorruptWithEnv = Get-PantheonEndpoints $epDir
    $env:PANTHEON_OLYMPUS_URL = ''
    Check 'corrupt settings.json fails closed for unoverridden endpoints so self-hosted tokens cannot leak to default servers' (
        -not $epCorrupt.olympus.ok -and $null -eq $epCorrupt.olympus.url -and
        -not $epCorrupt.dashboard.ok -and $null -eq $epCorrupt.dashboard.url -and
        $epCorruptWithEnv.olympus.ok -and $epCorruptWithEnv.olympus.url -eq 'https://env-override.example.test/api/mcp' -and
        -not $epCorruptWithEnv.dashboard.ok) "$($epCorrupt.olympus.error) | $($epCorruptWithEnv.olympus.url)"
    $savedSeatsPathEnv = $env:PANTHEON_SEATS_FILE
    try {
        Write-PantheonCache (Join-Path $epDir 'seat-registry.json') @{ seats = @([pscustomobject]@{ id='cached'; name='Cached'; tool='claude'; collector='pc-1'; machine='Desk' }) }
        $env:PANTHEON_SEATS_FILE = '"C:\team\seats.json"'
        $quotedFallback = @(Get-PantheonRegistry $epDir $false)
        $env:PANTHEON_SEATS_FILE = ''
        $corruptSeatsFallback = @(Get-PantheonRegistry $epDir $false)
        Check 'quoted PANTHEON_SEATS_FILE and corrupt settings.json fall back cleanly to cached seats instead of throwing or falling through' (
            $quotedFallback.Count -eq 1 -and $quotedFallback[0].id -eq 'cached' -and
            $corruptSeatsFallback.Count -eq 1 -and $corruptSeatsFallback[0].id -eq 'cached') "$($quotedFallback.Count)/$($corruptSeatsFallback.Count)"
    } finally { $env:PANTHEON_SEATS_FILE = $savedSeatsPathEnv }
    $scoreWarnBuf = New-Object IO.StringWriter; $savedErr = [Console]::Error; [Console]::SetError($scoreWarnBuf)
    try {
        $scoreRes = & {
            function Get-PantheonToken($Path) { New-Object Security.SecureString }
            function Get-PantheonDayScores($Token, $Uri) { throw 'synthetic dashboard timeout' }
            Get-PantheonScoreState $epDir $true $now @{ ok = $true; url = 'https://scores.example.test/today'; error = '' }
        }
    } finally { [Console]::SetError($savedErr) }
    Check 'Get-PantheonScoreState logs Company Dashboard failures via Write-PantheonWarn' (
        $scoreRes.status -eq 'unavailable' -and [string]$scoreWarnBuf -match '(?m)^warn: scores ') "$($scoreRes.status) | $([string]$scoreWarnBuf)"
} finally {
    $env:PANTHEON_OLYMPUS_URL = $savedOlyEnv
    $env:PANTHEON_DASHBOARD_URL = $savedDashEnv
}
$tlsEnabled = (([Net.ServicePointManager]::SecurityProtocol -band [Net.SecurityProtocolType]::Tls12) -eq [Net.SecurityProtocolType]::Tls12)
Check 'collector opts into TLS 1.2 before calling Olympus or Company Dashboard' $tlsEnabled ([Net.ServicePointManager]::SecurityProtocol)
$tsWrap = [pscustomobject]@{ bad = (ConvertTo-PantheonTimestamp 'not-a-time'); empty = (ConvertTo-PantheonTimestamp '') }
$nullWireReading = Reading 'station-a' 'claude' 30 @(
    [pscustomobject]@{name='Week';kind='weekly';usedPercent=12;resetsAt='not-a-time'},
    [pscustomobject]@{name='Session';kind='session';usedPercent=4;resetsAt=''}
) $null
$nullWireReading | Add-Member -NotePropertyName redeemableResets -NotePropertyValue ([pscustomobject]@{
    status='available'; count=1; expiresAt='not-a-time'; source='src'
})
$nullWireRow = @(Get-PantheonRows $seats @($nullWireReading) @() $now $false | Where-Object id -eq 'alpha')[0]
$nullWireJson = (ConvertTo-Json -InputObject $nullWireRow -Depth 9 -Compress) | ConvertFrom-Json
$nullScore = ConvertFrom-PantheonDayScore ([pscustomobject]@{id='alpha';score=72;band='amber';weakest='missing';computedAt='x';parts=@([pscustomobject]@{key='k';label='L';weight=1;share=1;why='ok'})})
$badScoreWrap = [pscustomobject]@{ s = (ConvertFrom-PantheonDayScore ([pscustomobject]@{id='INVALID';parts=@()})) }
Check 'missing timestamps, non-Grok subscriptions and day scores emit real JSON null instead of empty objects' (
    $tsWrap.PSObject.Properties['bad'].TypeNameOfValue -eq 'System.Object' -and
    $tsWrap.PSObject.Properties['empty'].TypeNameOfValue -eq 'System.Object' -and
    $nullWireRow.PSObject.Properties['subscription'].TypeNameOfValue -eq 'System.Object' -and
    $nullWireRow.PSObject.Properties['reset'].TypeNameOfValue -eq 'System.Object' -and
    $nullWireRow.weeklyAll.PSObject.Properties['reset'].TypeNameOfValue -eq 'System.Object' -and
    $nullWireRow.PSObject.Properties['sessionReset'].TypeNameOfValue -eq 'System.Object' -and
    $nullWireRow.redeemableResets.PSObject.Properties['expiresAt'].TypeNameOfValue -eq 'System.Object' -and
    $badScoreWrap.PSObject.Properties['s'].TypeNameOfValue -eq 'System.Object' -and
    $nullScore.PSObject.Properties['weakest'].TypeNameOfValue -eq 'System.Object' -and
    $null -eq $nullWireJson.subscription -and $null -eq $nullWireJson.reset -and
    $null -eq $nullWireJson.weeklyAll.reset -and $null -eq $nullWireJson.sessionReset -and
    $null -eq $nullWireJson.redeemableResets.expiresAt) "$($nullWireRow.PSObject.Properties['subscription'].TypeNameOfValue)/$($nullWireRow.PSObject.Properties['reset'].TypeNameOfValue)"
$ghRegFolder = Join-Path $Root ('gh-reg-' + [Guid]::NewGuid().ToString('n'))
[void][IO.Directory]::CreateDirectory($ghRegFolder)
$savedRegEnv = $env:PANTHEON_REGISTRY_DIR; $savedGhSeatsEnv = $env:PANTHEON_SEATS_FILE
try {
    $env:PANTHEON_REGISTRY_DIR = ''; $env:PANTHEON_SEATS_FILE = ''
    $ghRes = & {
        $script:ghReads = 0; $script:ghFail = $false
        function Get-Command([string]$Name, $ErrorAction) {
            if ($Name -eq 'gh.exe') { return [pscustomobject]@{ Source = 'fake-gh.exe' } }
            Microsoft.PowerShell.Core\Get-Command -Name $Name -ErrorAction $ErrorAction
        }
        function Read-PantheonRegistryFile($GitHubCli, $File) {
            $script:ghReads++
            if ($script:ghFail) { throw 'gh offline' }
            if ($File -eq 'accounts.json') { return $registry }
            return $machines
        }
        $first = @(Get-PantheonRegistry $ghRegFolder $false)
        $afterFirst = $script:ghReads
        $cachedHit = @(Get-PantheonRegistry $ghRegFolder $false)
        $afterHit = $script:ghReads
        [IO.File]::SetLastWriteTimeUtc((Join-Path $ghRegFolder 'seat-registry.json'), [DateTime]::UtcNow.AddMinutes(-31))
        $expiredHit = @(Get-PantheonRegistry $ghRegFolder $false)
        $afterExpired = $script:ghReads
        $script:ghFail = $true
        $fallbackHit = @(Get-PantheonRegistry $ghRegFolder $true)
        $emptyDir = Join-Path $Root ('gh-empty-' + [Guid]::NewGuid().ToString('n'))
        [void][IO.Directory]::CreateDirectory($emptyDir)
        $emptyErr = ''
        try { $null = Get-PantheonRegistry $emptyDir $false } catch { $emptyErr = $_.Exception.Message }
        @{ first=$first.Count; afterFirst=$afterFirst; cachedHit=$cachedHit.Count; afterHit=$afterHit
            expiredHit=$expiredHit.Count; afterExpired=$afterExpired; fallbackHit=$fallbackHit.Count; emptyErr=$emptyErr }
    }
    Check 'Get-PantheonRegistry uses gh.exe, honors the 30-minute cache TTL, and falls back cleanly when offline' (
        $ghRes.first -eq 4 -and $ghRes.afterFirst -eq 2 -and $ghRes.cachedHit -eq 4 -and $ghRes.afterHit -eq 2 -and
        $ghRes.expiredHit -eq 4 -and $ghRes.afterExpired -eq 4 -and $ghRes.fallbackHit -eq 4 -and
        $ghRes.emptyErr -match 'GitHub CLI') (
        "reads=$($ghRes.afterFirst),$($ghRes.afterHit),$($ghRes.afterExpired) fb=$($ghRes.fallbackHit)")
} finally { $env:PANTHEON_REGISTRY_DIR = $savedRegEnv; $env:PANTHEON_SEATS_FILE = $savedGhSeatsEnv }
$originalLocal = $env:LOCALAPPDATA
$originalRegistry = $env:PANTHEON_REGISTRY_DIR
try {
    $env:LOCALAPPDATA = Join-Path $Root ([Guid]::NewGuid().ToString('n'))
    $env:PANTHEON_REGISTRY_DIR = $Root
    $none = Get-PantheonSnapshot $false
    Check 'first open explains the missing token before using the network' ($none.status -eq 'no_token' -and $none.message -match 'olympus.read') $none.status
    $testToken = New-Object Security.SecureString
    'fixture-value'.ToCharArray() | ForEach-Object { $testToken.AppendChar($_) }
    Save-PantheonToken -Token $testToken
    Save-PantheonToken -Token $testToken
    $stored = Get-PantheonToken
    $encrypted = [IO.File]::ReadAllText((Join-Path $env:LOCALAPPDATA 'PantheonWidget\olympus-token.dpapi'))
    Check 'user-scoped token round trips and can be replaced without exposing its value on disk' ($stored.Length -eq $testToken.Length -and -not $encrypted.Contains('fixture-value')) $stored.Length
    Write-PantheonCache (Join-Path $Root 'accounts.json') $registry
    Write-PantheonCache (Join-Path $Root 'machines.json') $machines
    $script:dashCalls = 0; $script:dashAuth = @(); $script:olympusAuth = @(); $script:dashMode = 'ok'; $script:dashReply = $null; $script:olympusMode = 'ok'
    function Invoke-RestMethod($Method, $Uri, $Headers, $Body, $ContentType, $MaximumRedirection, $TimeoutSec, $ErrorAction) {
        if ($Uri -eq 'https://dashboard.solarityai.com/api/scores/today') {
            if ($Method -ne 'Get' -or $MaximumRedirection -ne 0 -or -not $TimeoutSec) { throw 'Unexpected dashboard request.' }
            $script:dashCalls++
            $script:dashAuth += [string]$Headers.Authorization
            if ($script:dashMode -eq '401') { throw (New-Object Net.WebException 'The remote server returned an error: (401) Unauthorized.') }
            if ($script:dashMode -eq 'timeout') { throw (New-Object Net.WebException 'The operation has timed out.') }
            return $script:dashReply
        }
        $script:olympusAuth += [string]$Headers.Authorization
        if ($script:olympusMode -eq '401') { throw (New-Object Net.WebException 'The remote server returned an error: (401) Unauthorized.') }
        $request = ConvertFrom-Json $Body
        if ($Method -ne 'Post' -or $Uri -ne 'https://olympus-pantheon.up.railway.app/api/mcp' -or
                $MaximumRedirection -ne 0 -or $Headers.Authorization -notlike 'Bearer *' -or
                $request.method -ne 'tools/call' -or $request.params.name -ne 'olympus_ai_usage' -or
                -not $request.params.arguments.crossDomain) { throw 'Unexpected test request.' }
        return @{ result=@{isError=$false; structuredContent=@{quotas=@{ readings=$readings }}} }
    }
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $readings = @(
        Reading 'other' 'antigravity' 1 @((Window 'Gemini · week' 'weekly' 0)) 'antigravity_closed'
        Reading 'cli-station' 'antigravity' 30 @((Window 'Gemini · week' 'weekly' 2),(Window 'Gemini · 5 hours' 'session' 7),
            (Window 'Claude and GPT · week' 'weekly' 30),(Window 'Claude and GPT · 5 hours' 'session' 60)) $null
    )
    $snapshot = Get-PantheonSnapshot $true
    Check 'collector entry point reads local registry and builds both pools' ($snapshot.status -eq 'ok' -and $snapshot.seats.Count -eq 5) $snapshot.status
    Check 'without a score token the weekly view works and the dashboard is never called' (
        $snapshot.scoresStatus -eq 'no_token' -and $script:dashCalls -eq 0 -and $snapshot.scoresMessage -match 'score token' -and
        @($snapshot.seats | Where-Object { $null -ne $_.score }).Count -eq 0) $snapshot.scoresStatus
    $snapGemini = $snapshot.seats | Where-Object id -eq 'dual:gemini'
    $snapClaude = $snapshot.seats | Where-Object id -eq 'dual:claude-gpt'
    Check 'normal snapshot selects alternate CLI collector for both Antigravity pools' (
        -not $snapGemini.stale -and $snapGemini.weekly -eq 2 -and $snapGemini.fiveHour -eq 7 -and
        -not $snapClaude.stale -and $snapClaude.weekly -eq 30 -and $snapClaude.fiveHour -eq 60) "$($snapGemini.weekly),$($snapClaude.weekly)"
    # Exercise the normal PowerShell 5.1 process boundary with a non-ASCII label and an OEM output code page.
    $registry.accounts[0].label = 'Café'
    Write-PantheonCache (Join-Path $Root 'accounts.json') $registry
    $entry = (Join-Path $Dir 'pantheon-usage.ps1').Replace("'", "''")
    $program = "`$ProgressPreference = 'SilentlyContinue'
        [Console]::OutputEncoding = [Text.Encoding]::GetEncoding(850)
        function Invoke-RestMethod { return @{ result=@{isError=`$false; structuredContent=@{quotas=@{readings=@()}}} } }
        & '$entry'"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($program))
    $info = New-Object Diagnostics.ProcessStartInfo (Join-Path $PSHOME 'powershell.exe')
    $info.Arguments = "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $encoded"
    $info.UseShellExecute = $false; $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.StandardOutputEncoding = [Text.UTF8Encoding]::new($false, $true)
    $process = [Diagnostics.Process]::Start($info)
    try {
        $out = $process.StandardOutput.ReadToEnd()
        $process.WaitForExit()
        $emitted = ConvertFrom-Json $out
        Check 'PowerShell process emits a UTF-8 seat label, independently of the OEM code page' ($process.ExitCode -eq 0 -and 'Café' -in $emitted.seats.name) $emitted.status
        $storedPool = $emitted.seats | Where-Object id -eq 'dual:claude-gpt'
        Check 'restarted collector preserves the last readable percentage and original age' (
            $storedPool.stale -and $storedPool.weekly -eq 30 -and $storedPool.lastRead -eq $now-30) $storedPool.lastRead
    } finally { $process.Dispose() }
    # Same live collector and CLI used by the installed widget, with the HTTP transport stubbed above.
    if (Test-FilterMatchesAny @(
        'snapshot command exits successfully with exactly the two PNGs',
        'snapshot overview.png decodes as a nonblank PNG',
        'snapshot pill.png decodes as a nonblank PNG',
        'snapshot overview fills the primary work area and pill stays taskbar sized',
        'repeat snapshot reflects a smaller live roster')) {
    $snapDir = Join-Path $Root 'snapshot [fixture]'
    $widget = Join-Path $Dir 'pantheon-widget.ps1'
    & $widget -Snapshot $snapDir
    $snapshotExit = $LASTEXITCODE
    $files = @(Get-ChildItem -LiteralPath $snapDir -File | Sort-Object Name)
    Check 'snapshot command exits successfully with exactly the two PNGs' (
        $snapshotExit -eq 0 -and ($files.Name -join ',') -eq 'overview.png,pill.png') $snapshotExit
    Add-Type -AssemblyName PresentationFramework, System.Drawing
    $dimensions = @{}
    foreach ($file in $files) {
        $bitmap = [Drawing.Bitmap]::FromFile($file.FullName)
        try {
            Check "snapshot $($file.Name) decodes as a nonblank PNG" (
                $bitmap.RawFormat.Guid -eq [Drawing.Imaging.ImageFormat]::Png.Guid -and
                $bitmap.GetPixel([int]($bitmap.Width/2), [int]($bitmap.Height/2)).A -gt 0) $bitmap.Size
            $dimensions[$file.Name] = $bitmap.Size
        } finally { $bitmap.Dispose() }
    }
    $dpi = [Windows.Media.VisualTreeHelper]::GetDpi([Windows.Controls.Border]::new()).DpiScaleX
    $area = [Windows.SystemParameters]::WorkArea
    $overview = $dimensions['overview.png']
    $fullPill = $dimensions['pill.png']
    Check 'snapshot overview fills the primary work area and pill stays taskbar sized' (
        [Math]::Abs($overview.Width - $area.Width * $dpi) -le 1 -and
        [Math]::Abs($overview.Height - $area.Height * $dpi) -le 1 -and
        [Math]::Abs($fullPill.Height - 34 * $dpi) -le 1) "$overview, $fullPill"
    # Changing the registry changes the rendered pill even when writing to the same folder.
    $oneAccount = @{accounts=@($registry.accounts[0])}
    Write-PantheonCache (Join-Path $Root 'accounts.json') $oneAccount
    try {
        & $widget -Snapshot $snapDir
        $pill = [Drawing.Bitmap]::FromFile((Join-Path $snapDir 'pill.png'))
        try { Check 'repeat snapshot reflects a smaller live roster' (
            $LASTEXITCODE -eq 0 -and $pill.Width -lt $fullPill.Width) $pill.Width }
        finally { $pill.Dispose() }
    } finally {
        Write-PantheonCache (Join-Path $Root 'accounts.json') $registry
        $null = Get-PantheonRegistry (Join-Path $env:LOCALAPPDATA 'PantheonWidget') $true
    }
    }
    $env:PANTHEON_REGISTRY_DIR = Join-Path $Root 'unavailable-checkout'
    $cached = Get-PantheonSnapshot $true
    Check 'saved roster survives a temporarily unavailable registry' ($cached.status -eq 'ok' -and $cached.seats.Count -eq 5) $cached.seats.Count

    # Day scores from Company Dashboard, with their own token.
    $scoreToken = New-Object Security.SecureString
    'score-fixture'.ToCharArray() | ForEach-Object { $scoreToken.AppendChar($_) }
    Save-PantheonToken -Token $scoreToken -Kind scores
    $scoreFile = [IO.File]::ReadAllText((Join-Path $env:LOCALAPPDATA 'PantheonWidget\day-scores-token.dpapi'))
    Check 'the score token is stored apart from the Olympus token and encrypted' (
        (Get-PantheonToken).Length -eq 13 -and (Get-PantheonToken -Kind scores).Length -eq 13 -and -not $scoreFile.Contains('score-fixture')) $scoreFile.Length
    $today = Get-PantheonChicagoDay ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
    $script:dashReply = ConvertFrom-Json ('{"day":"' + $today + '","seats":[
      {"id":"alpha","label":"Alpha","score":72,"band":"amber","weakest":"commits","computedAt":"x","parts":[
        {"key":"commits","label":"Commits","weight":30,"share":0.5,"points":15,"why":"Lost 18.8 points: few commits today"},
        {"key":"reviews","label":"Reviews","weight":20,"share":null,"points":null,"why":"No data"},
        {"key":"uptime","label":"Uptime","weight":50,"share":1,"points":50,"why":"Online all day"}]},
      {"id":"dual","label":"Dual","score":null,"band":"unknown","weakest":null,"computedAt":"x","parts":[
        {"key":"commits","label":"Commits","weight":30,"share":null,"points":null,"why":"No data"}]},
      {"id":"beta","label":"Beta","score":85,"band":"purple","weakest":null,"computedAt":"x","parts":[]},
      {"id":"new","label":"New","score":101,"band":"green","weakest":null,"computedAt":"x","parts":[]}]}')
    $script:olympusAuth = @()
    $scored = Get-PantheonSnapshot $true
    $alphaScore = ($scored.seats | Where-Object id -eq 'alpha').score
    Check 'only the score token goes to the dashboard and only the Olympus token to Olympus' (
        $script:dashCalls -eq 1 -and ($script:dashAuth -join ',') -eq 'Bearer score-fixture' -and
        $script:olympusAuth.Count -ge 1 -and @($script:olympusAuth | Where-Object { $_ -ne 'Bearer fixture-value' }).Count -eq 0) ($script:dashAuth -join ',')
    Check 'a seat score arrives with its band and the weakest part without the points prefix' (
        $scored.scoresStatus -eq 'ok' -and $alphaScore.score -eq 72 -and $alphaScore.band -eq 'amber' -and
        $alphaScore.weakest -eq 'commits' -and $alphaScore.weakestWhy -eq 'few commits today') "$($scored.scoresStatus),$($alphaScore.score)"
    $lostParts = @($alphaScore.parts)
    Check 'points lost spread each weight over the parts that had data' (
        $lostParts.Count -eq 3 -and [Math]::Abs($lostParts[0].lost - 18.75) -lt 0.001 -and $null -eq $lostParts[1].lost -and $lostParts[2].lost -eq 0) (($lostParts.lost) -join ',')
    $pools = @($scored.seats | Where-Object seatId -eq 'dual')
    Check 'both Antigravity pool rows share their seat score, a missing score stays unknown' (
        $pools.Count -eq 2 -and @($pools | Where-Object { $null -eq $_.score -or $null -ne $_.score.score -or $_.score.band -ne 'unknown' }).Count -eq 0) $pools.Count
    Check 'a malformed band or an out-of-range score is dropped, not shown' (
        $null -eq ($scored.seats | Where-Object id -eq 'beta').score -and $null -eq ($scored.seats | Where-Object id -eq 'new').score) 'beta,new'
    $script:dashMode = 'timeout'
    $fromCache = Get-PantheonSnapshot $false
    Check 'within 5 minutes the saved scores are used without calling the dashboard' (
        $script:dashCalls -eq 1 -and $fromCache.scoresStatus -eq 'ok' -and ($fromCache.seats | Where-Object id -eq 'alpha').score.score -eq 72) $script:dashCalls
    $stillCached = Get-PantheonSnapshot $true
    Check 'a refresh calls the dashboard and a timeout keeps today''s saved scores' (
        $script:dashCalls -eq 2 -and $stillCached.scoresStatus -eq 'ok' -and ($stillCached.seats | Where-Object id -eq 'alpha').score.score -eq 72) $script:dashCalls
    $emptyFolder = Join-Path $Root ([Guid]::NewGuid().ToString('n'))
    [void][IO.Directory]::CreateDirectory($emptyFolder)
    $timedOut = Get-PantheonScoreState $emptyFolder $true ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
    Check 'a timeout with nothing saved says scores are unavailable' ($timedOut.status -eq 'unavailable' -and $timedOut.byId.Count -eq 0) $timedOut.status
    $script:dashMode = 'ok'
    $script:dashReply.day = '2000-01-01'
    $wrongDay = Get-PantheonScoreState $emptyFolder $true ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
    Check 'a reply for another day is dropped' ($wrongDay.status -eq 'unavailable' -and $wrongDay.byId.Count -eq 0 -and
        -not (Test-Path (Join-Path $emptyFolder 'day-scores.json'))) $wrongDay.status
    $script:dashMode = '401'
    $refused = Get-PantheonSnapshot $true
    Check 'a refused score token says so and leaves the weekly rows and status unchanged' (
        $refused.scoresStatus -eq 'unauthorized' -and $refused.status -eq 'ok' -and $refused.seats.Count -eq 5 -and
        ($refused.seats | Where-Object id -eq 'dual:claude-gpt').weekly -eq $stillCached.seats.Where({ $_.id -eq 'dual:claude-gpt' })[0].weekly -and
        @($refused.seats | Where-Object { $null -ne $_.score }).Count -eq 0) $refused.scoresStatus
    # QA-01: a refused Olympus token is its own state, not a connection problem, and the saved rows stay as last known.
    $script:dashMode = 'ok'; $script:olympusMode = '401'
    $stderr = New-Object IO.StringWriter; $realErr = [Console]::Error; [Console]::SetError($stderr)
    try { $olympusRefused = Get-PantheonSnapshot $true } finally { [Console]::SetError($realErr) }
    $script:olympusMode = 'ok'
    Check 'a failed Olympus read leaves a warn: line with its cause on stderr for the widget log, never a token' (
        [string]$stderr -match '(?m)^warn: olympus 401' -and [string]$stderr -notmatch '(?i)bearer|token') ([string]$stderr)
    Check 'TC-434 a refused Olympus token says so and keeps the saved rows as stale' (
        $olympusRefused.status -eq 'unauthorized' -and $olympusRefused.message -and $olympusRefused.seats.Count -eq 5 -and
        @($olympusRefused.seats | Where-Object { -not $_.stale }).Count -eq 0) $olympusRefused.status
    # Custom service URLs in settings.json route requests to those addresses; invalid URLs fail closed without sending tokens.
    $customSettings = Join-Path $env:LOCALAPPDATA 'PantheonWidget\settings.json'
    Write-PantheonCache $customSettings @{
        olympus_url = 'https://team-olympus.example.test/api/mcp'
        dashboard_url = 'https://team-dash.example.test/api/scores/today'
    }
    $script:dashReply.day = $today
    $customRes = & {
        $seenUris = New-Object Collections.ArrayList
        function Invoke-RestMethod($Method, $Uri, $Headers, $Body, $ContentType, $MaximumRedirection, $TimeoutSec, $ErrorAction) {
            [void]$seenUris.Add("$Method $Uri")
            if ($Uri -eq 'https://team-dash.example.test/api/scores/today') { return $script:dashReply }
            return @{ result=@{isError=$false; structuredContent=@{quotas=@{ readings=$readings }}} }
        }
        $snap = Get-PantheonSnapshot $true
        Write-PantheonCache $customSettings @{
            olympus_url = 'http://insecure.example.test/api/mcp'
            dashboard_url = 'http://insecure.example.test/api/scores/today'
        }
        $beforeBad = $seenUris.Count
        $badSnap = Get-PantheonSnapshot $true
        @{ snap=$snap; badSnap=$badSnap; uris=@($seenUris); callsDuringBad=($seenUris.Count - $beforeBad) }
    }
    Remove-Item -LiteralPath $customSettings -Force -ErrorAction SilentlyContinue
    Check 'configured olympus_url and dashboard_url route requests to the team services' (
        $customRes.snap.status -eq 'ok' -and $customRes.snap.scoresStatus -eq 'ok' -and
        ($customRes.uris -contains 'Post https://team-olympus.example.test/api/mcp') -and
        ($customRes.uris -contains 'Get https://team-dash.example.test/api/scores/today')) ($customRes.uris -join '; ')
    Check 'invalid configured addresses fail closed without making any HTTP request or sending tokens' (
        $customRes.callsDuringBad -eq 0 -and $customRes.badSnap.status -eq 'error' -and
        $customRes.badSnap.message -match 'Invalid olympus_url' -and
        $customRes.badSnap.scoresStatus -eq 'unavailable' -and
        $customRes.badSnap.scoresMessage -match 'Invalid dashboard_url') "calls=$($customRes.callsDuringBad) $($customRes.badSnap.message)"
} finally {
    $env:LOCALAPPDATA = $originalLocal
    $env:PANTHEON_REGISTRY_DIR = $originalRegistry
}
. (Join-Path $PSScriptRoot 'test-pantheon-alerts.ps1')
$runViewTests = (-not $filterPattern) -or
    (([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'test-pantheon-view.ps1')) + "`n" + [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'test-pantheon-pill.ps1'))) -ilike $filterPattern)
if ($runViewTests) {
    . (Join-Path $PSScriptRoot 'test-pantheon-view.ps1')
} else {
    $wAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Dir 'pantheon-widget.ps1'), [ref]$null, [ref]$null)
    $wWant = 'ConvertTo-UtcTime', 'ConvertTo-Unix', 'Test-QuotaPercentDecimal', 'Format-QuotaPercent', 'Format-UsedShare'
    foreach ($fn in $wAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $wWant -contains $n.Name }, $true)) { . ([scriptblock]::Create($fn.Extent.Text)) }
    $script:Inv = [Globalization.CultureInfo]::InvariantCulture
    . (Join-Path $Dir 'pantheon-view.ps1')
}
# Fixed instants with an explicit zone keep clock assertions independent of the runner's zone, while the default call
# verifies that omitted zones format in the PC's local time (#639).
$noon = [DateTimeOffset]::Parse('2026-01-12T18:00:00Z').ToUnixTimeSeconds()
$hour = 3600
$centralTz = [TimeZoneInfo]::FindSystemTimeZoneById('Central Standard Time')
$tokyoTz = [TimeZoneInfo]::CreateCustomTimeZone('Test-JST', [TimeSpan]::FromHours(9), 'Test-JST', 'Test-JST')
$sample = @{weekly=80; lastRead=$noon; reset=($noon + 57 * $hour); pace2h=5; pace2hPartial=$false; pace24h=1}
$localDefault = Get-PantheonForecast $sample $true $noon
$localToday = [TimeZoneInfo]::ConvertTime([DateTimeOffset]::FromUnixTimeSeconds($noon), [TimeZoneInfo]::Local)
$localEnd = [TimeZoneInfo]::ConvertTime([DateTimeOffset]::FromUnixTimeSeconds($noon + 4 * $hour), [TimeZoneInfo]::Local)
$localFmt = if ($localEnd.Date -eq $localToday.Date) { 'HH:mm' } else { 'ddd HH:mm' }
$localWant = $localEnd.ToString($localFmt, [Globalization.CultureInfo]::InvariantCulture)
Check 'default forecast formats Runs out in the PC local time zone rather than hardcoding Central time (#639)' (
    $localDefault.runsOut -eq $localWant -and $localDefault.beforeReset -eq '2 d 5 h' -and $localDefault.warning) "$($localDefault.runsOut) vs $localWant"
$tokyoForecast = Get-PantheonForecast $sample $true $noon $tokyoTz
Check 'a non-Central time zone formats Runs out in that zone and keeps the same elapsed lead (#639)' (
    $tokyoForecast.runsOut -eq '07:00' -and $tokyoForecast.beforeReset -eq '2 d 5 h' -and $tokyoForecast.warning -and
    $tokyoForecast.detail -like '*2 h*5.0%/h*07:00*2 d 5 h early*24 h*1.0%/h*23:00*1 d 13 h early*') $tokyoForecast.detail
$forecast = Get-PantheonForecast $sample $true $noon $centralTz
Check '2 h pace predicts a same-day clock and a positive 2 d 5 h lead' (
    $forecast.runsOut -eq '16:00' -and $forecast.beforeReset -eq '2 d 5 h' -and $forecast.warning) $forecast.runsOut
Check 'both rates and the next-day forecast use the same real weekly reset' (
    $forecast.detail -like '*2 h*5.0%/h*16:00*2 d 5 h early*24 h*1.0%/h*Tue 08:00*1 d 13 h early*') $forecast.detail
Check 'redrawing the same reading 5 minutes later does not move the forecast' (
    (Get-PantheonForecast $sample $true ($noon + 300) $centralTz).runsOut -eq '16:00') ''
$sample.pace2hPartial = $true
$short = Get-PantheonForecast $sample $true $noon $centralTz
Check 'short history marks the time, lead and hourly rate as estimates' (
    $short.runsOut -eq '~16:00' -and $short.beforeReset -eq '~2 d 5 h' -and $short.detail -like '*~5.0%/h*Less than 2 h*') $short.detail
$sample.pace2h = 0
Check 'a real zero from short history still marks its estimate' (
    (Get-PantheonForecast $sample $true $noon $centralTz).runsOut -eq '~✅ lasts to reset') ''
$sample.pace2hPartial = $false
$sample.reset = $noon + 10 * $hour
foreach ($rate in 0, 1, 2) {
    $sample.pace2h = $rate
    $safe = Get-PantheonForecast $sample $true $noon $centralTz
    Check "a rate of $rate lasting to or beyond reset has no warning or made-up lead" (
        $safe.runsOut -eq '✅ lasts to reset' -and $safe.beforeReset -eq 'On track' -and -not $safe.warning) $safe.runsOut
}
$sample.pace2h = 2.001
$soon = Get-PantheonForecast $sample $true $noon $centralTz
Check 'a small positive lead warns even when it is under 1 h, without first rounding the rate' (
    $soon.beforeReset -eq '<1 h' -and $soon.warning -and $soon.detail -like '*24 h*✅ lasts to reset*') $soon.detail
$sample.pace2h = $null
$missing = Get-PantheonForecast $sample $true $noon $centralTz
Check 'a missing short rate never borrows the known daily rate' (
    $missing.runsOut -eq 'No history' -and $missing.beforeReset -eq 'No history' -and -not $missing.warning -and $missing.detail -like '*2 h · No history*24 h*1.0%/h*') $missing.detail
$sample.pace24h = $null
$sample.weekly = 100
$full = Get-PantheonForecast $sample $true $noon $centralTz
Check 'already used up wins even without a rate, with no invented exhaustion time' (
    $full.runsOut -eq 'used up' -and $full.beforeReset -eq 'Time unknown' -and -not $full.warning) $full.runsOut
Check 'an old full reading cannot claim exhaustion' ((Get-PantheonForecast $sample $false $noon $centralTz).runsOut -eq 'Stale') ''
$sample.weekly = $null
$sample.pace2h = 5
Check 'missing usage does not predict a time' ((Get-PantheonForecast $sample $true $noon $centralTz).runsOut -eq 'Waiting') ''
$sample.weekly = 80
foreach ($reset in $null, $noon, ($noon - 1)) {
    $sample.reset = $reset
    $unknown = Get-PantheonForecast $sample $true $noon $centralTz
    Check "no forecast with an unknown or expired reset ($reset)" (
        $unknown.runsOut -eq 'Waiting' -and $unknown.beforeReset -eq 'Waiting' -and -not $unknown.warning) $unknown.runsOut
}
$spring = [DateTimeOffset]::Parse('2026-03-08T07:30:00Z').ToUnixTimeSeconds()
$jump = Get-PantheonRunout 95 5 ($spring + 25 * $hour) $spring $spring $false $centralTz
Check 'daylight saving skips a clock hour in the active zone, while the lead stays 24 elapsed hours' (
    $jump.runsOut -eq '03:30' -and $jump.beforeReset -eq '1 d 0 h') $jump.runsOut
$late = [DateTimeOffset]::Parse('2026-07-02T04:30:00Z').ToUnixTimeSeconds()
$overnight = Get-PantheonRunout 97 3 ($late + 2 * $hour) $late $late $false $centralTz
Check 'a change of local day adds the weekday even within a single universal day' (
    $overnight.runsOut -eq 'Thu 00:30' -and $overnight.beforeReset -eq '0 d 1 h') $overnight.runsOut
$rateLabels = @(foreach ($rate in 0, 0.25, 2.6, 98.99, 99, 99.876, 100) {
    $seat = @{tool='grok';weekly=34;lastRead=$noon;reset=($noon + 48 * $hour);pace2h=$rate}
    ((Get-PantheonForecast $seat $true $noon).detail -split '[\r\n]')[0] -replace '^Last 2 h · ','' -replace ' →.*$',''
})
Check 'Grok hourly rates retain positive sub-percent usage and reserve 2 decimals for the 99 percent band' (
    ($rateLabels -join '|') -eq '0%/h|<1%/h|3%/h|98%/h|99.00%/h|99.87%/h|100%/h') ($rateLabels -join '|')
# Checked stale cause from Olympus is kept on stale rows and ignored on fresh rows; failed push never hides a good reading.
$goodBeta = Reading 'station-a' 'codex' 60 @((Window 'Week' 'weekly' 18)) $null
$badBeta = Reading 'station-b' 'codex' 10 @((Window 'Week' 'weekly' 99)) 'http_401'
$badBeta | Add-Member -NotePropertyName staleCause -NotePropertyValue 'sign-in expired on station-b'
$mixedBeta = @(Get-PantheonRows $seats @($goodBeta, $badBeta) @() $now $false) | Where-Object id -eq 'beta'
Check 'a newer failed push from another collector never hides a good reading or marks it stale' (
    -not $mixedBeta.stale -and $mixedBeta.weekly -eq 18 -and $null -eq $mixedBeta.staleCause) "$($mixedBeta.stale)/$($mixedBeta.weekly)/$($mixedBeta.staleCause)"
$staleAlpha = Reading 'station-a' 'claude' 7200 @((Window 'Week' 'weekly' 45)) $null
$staleAlpha | Add-Member -NotePropertyName staleCause -NotePropertyValue 'Test station is off since 12:09'
$staleAlphaRow = @(Get-PantheonRows $seats @($staleAlpha) @() $now $false) | Where-Object id -eq 'alpha'
Check 'a stale reading carries the checked staleCause from Olympus' (
    $staleAlphaRow.stale -and $staleAlphaRow.staleCause -eq 'Test station is off since 12:09') "$($staleAlphaRow.staleCause)"
$priorBeta = @(Get-PantheonRows $seats @($goodBeta) @() $now $false)
$erroredBeta = Reading 'station-a' 'codex' 7200 @((Window 'Week' 'weekly' 98)) 'http_401'
$erroredBeta | Add-Member -NotePropertyName staleCause -NotePropertyValue 'sign-in expired on Test station'
$erroredBetaRow = @(Get-PantheonRows $seats @($erroredBeta) $priorBeta $now $false) | Where-Object id -eq 'beta'
Check 'an errored reading surfaces staleCause while preserving prior cached values' (
    $erroredBetaRow.stale -and $erroredBetaRow.weekly -eq 18 -and $erroredBetaRow.staleCause -eq 'sign-in expired on Test station') "$($erroredBetaRow.weekly)/$($erroredBetaRow.staleCause)"
# Kronos, 2026-12-20: Olympus says since when; a host that now sends its failed Grok read as unreadable says why.
$oldGrok = Reading 'station-current' 'grok' 93600 @((Window 'Week' 'weekly' 100)) $null
$oldGrok | Add-Member -NotePropertyName staleCause -NotePropertyValue 'no fresh reading from Chariot since Dec 19 18:27'
$unreadGrok = Reading 'east' 'grok' 300 @() 'run_failed'
$unreadRow = @(Get-PantheonRows $grokSeat @($oldGrok, $unreadGrok) @() $now $false)
Check 'an unreadable Grok push keeps the Kronos row stale with Olympus''s cause and the reader''s error' (
    $unreadRow.Count -eq 1 -and $unreadRow[0].name -eq 'Kronos' -and $unreadRow[0].stale -and
    $unreadRow[0].staleCause -eq 'no fresh reading from Chariot since Dec 19 18:27 · reader failed on east') "$($unreadRow[0].staleCause)"
$onlyUnread = @(Get-PantheonRows $grokSeat @($unreadGrok) @() $now $false)
Check 'a Kronos seat with only an unreadable push stays listed with the reader''s error' (
    $onlyUnread.Count -eq 1 -and $onlyUnread[0].stale -and $onlyUnread[0].staleCause -eq 'reader failed on east') "$($onlyUnread[0].staleCause)"
# Usage request retries once on a timeout before failing, and never retries non-timeout errors (#664).
& {
    $tok = New-Object Security.SecureString
    'tok'.ToCharArray() | ForEach-Object { $tok.AppendChar($_) }
    $rtState = @{ calls = 0; mode = 'timeout-once' }
    function Invoke-RestMethod {
        $rtState.calls++
        if ($rtState.mode -eq 'timeout-once' -and $rtState.calls -eq 1) {
            throw (New-Object Net.WebException('The operation has timed out', [Net.WebExceptionStatus]::Timeout))
        }
        if ($rtState.mode -eq 'timeout-always') {
            throw (New-Object Net.WebException('The operation has timed out', [Net.WebExceptionStatus]::Timeout))
        }
        if ($rtState.mode -eq 'http-401') {
            throw (New-Object Net.WebException('The remote server returned an error: (401) Unauthorized.', [Net.WebExceptionStatus]::ProtocolError))
        }
        return @{ result = @{ isError = $false; structuredContent = @{ quotas = @{ readings = @(@{ collector = 'station-a'; tool = 'claude' }) } } } }
    }
    $r1 = @(Get-PantheonReadings $tok 'https://olympus.example.test/api/mcp' 0)
    Check 'Get-PantheonReadings retries once on timeout and succeeds when the retry answers' ($rtState.calls -eq 2 -and $r1.Count -eq 1) "calls=$($rtState.calls) count=$($r1.Count)"
    $rtState.calls = 0; $rtState.mode = 'timeout-always'; $t2Threw = $false
    try { $null = Get-PantheonReadings $tok 'https://olympus.example.test/api/mcp' 0 } catch { $t2Threw = $true }
    Check 'Get-PantheonReadings stops after 1 timeout retry instead of looping' ($rtState.calls -eq 2 -and $t2Threw) "calls=$($rtState.calls) threw=$t2Threw"
    $rtState.calls = 0; $rtState.mode = 'http-401'; $t3Threw = $false
    try { $null = Get-PantheonReadings $tok 'https://olympus.example.test/api/mcp' 0 } catch { $t3Threw = $true }
    Check 'Get-PantheonReadings does not retry non-timeout errors like HTTP 401' ($rtState.calls -eq 1 -and $t3Threw) "calls=$($rtState.calls) threw=$t3Threw"
}
# Seat registry schema checks name the exact bad or renamed field (#682).
$schemaCases = @(
    @{ name = 'missing accounts'; reg = (ConvertFrom-Json '{"seats":[]}'); mach = $machines; want = 'accounts\.json.*"accounts"' },
    @{ name = 'renamed machines'; reg = $registry; mach = (ConvertFrom-Json '{"hosts":[]}'); want = 'machines\.json.*"machines"' },
    @{ name = 'bad machine id'; reg = $registry; mach = (ConvertFrom-Json '{"machines":[{"name":"Box"}]}'); want = 'machines\[0\]\.id' },
    @{ name = 'missing label'; reg = (ConvertFrom-Json '{"accounts":[{"id":"alpha","provider":"anthropic"}]}'); mach = $machines; want = 'accounts\[0\]\.label' },
    @{ name = 'bad provider'; reg = (ConvertFrom-Json '{"accounts":[{"id":"alpha","label":"Alpha","provider":"unknown"}]}'); mach = $machines; want = 'accounts\[0\]\.provider' },
    @{ name = 'non-array account machines'; reg = (ConvertFrom-Json '{"accounts":[{"id":"alpha","label":"Alpha","provider":"anthropic","machines":"station"}]}'); mach = $machines; want = 'accounts\[0\]\.machines' },
    @{ name = 'non-object olympusCollectors'; reg = (ConvertFrom-Json '{"accounts":[{"id":"alpha","label":"Alpha","provider":"anthropic","olympusCollectors":"station-a"}]}'); mach = $machines; want = 'accounts\[0\]\.olympusCollectors' }
)
$schemaMisses = @()
foreach ($sc in $schemaCases) {
    $msg = ''
    try { $null = ConvertFrom-PantheonRegistry $sc.reg $sc.mach } catch { $msg = $_.Exception.Message }
    if ($msg -notmatch $sc.want) { $schemaMisses += "$($sc.name): '$msg'" }
}
Check 'ConvertFrom-PantheonRegistry names the exact bad or renamed field on schema errors' ($schemaMisses.Count -eq 0) ($schemaMisses -join '; ')
$badSeatsDir = Join-Path $Root 'schema-bad-seats'
[void][IO.Directory]::CreateDirectory($badSeatsDir)
[IO.File]::WriteAllText((Join-Path $badSeatsDir 'seats.json'), '{"seats":[{"id":"alpha","tool":"claude"}]}', (New-Object Text.UTF8Encoding($false)))
$badSeatsMsg = ''
$savedRegEnv = $env:PANTHEON_REGISTRY_DIR
$savedFileEnv = $env:PANTHEON_SEATS_FILE
try {
    $env:PANTHEON_REGISTRY_DIR = ''
    $env:PANTHEON_SEATS_FILE = ''
    try { $null = Get-PantheonRegistry $badSeatsDir $true } catch { $badSeatsMsg = $_.Exception.Message }
} finally {
    $env:PANTHEON_REGISTRY_DIR = $savedRegEnv
    $env:PANTHEON_SEATS_FILE = $savedFileEnv
}
Check 'Get-PantheonRegistry surfaces the bad field name from seats.json instead of a generic unavailable error' ($badSeatsMsg -match 'seats\[0\]\.name') $badSeatsMsg
# Collector writes collector-heartbeat on each completed poll so the watchdog can detect a hung collector (#684).
$hbDir = Join-Path $Root 'collector-hb'
[void][IO.Directory]::CreateDirectory($hbDir)
Write-PantheonCollectorHeartbeat $hbDir
$hbFile = Join-Path $hbDir 'collector-heartbeat'
$hbText = if ([IO.File]::Exists($hbFile)) { [IO.File]::ReadAllText($hbFile).Trim() } else { '' }
$hbParsed = [DateTimeOffset]::MinValue
Check 'Write-PantheonCollectorHeartbeat writes a valid UTC ISO-8601 timestamp file' (
    [IO.File]::Exists($hbFile) -and [DateTimeOffset]::TryParse($hbText, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$hbParsed)) $hbText
# Expired GitHub CLI sign-in surfaces a clear auth_expired state with or without cached seats (#663).
Check 'Test-PantheonGitHubAuthExpired recognizes expired/401 gh auth stderr and ignores non-auth failures' (
    (Test-PantheonGitHubAuthExpired 'gh: Bad credentials (HTTP 401)') -and
    (Test-PantheonGitHubAuthExpired 'To get started with GitHub CLI, please run: gh auth login') -and
    (Test-PantheonGitHubAuthExpired 'Your token has expired.') -and
    -not (Test-PantheonGitHubAuthExpired 'HTTP 502 Bad Gateway') -and
    -not (Test-PantheonGitHubAuthExpired '')) ''
& {
    $ghDir = Join-Path $Root 'gh-expired'
    [void][IO.Directory]::CreateDirectory($ghDir)
    $saveReg = $env:PANTHEON_REGISTRY_DIR; $saveFile = $env:PANTHEON_SEATS_FILE
    try {
        $env:PANTHEON_REGISTRY_DIR = ''; $env:PANTHEON_SEATS_FILE = ''
        function Get-Command { return [pscustomobject]@{ Source = 'gh.exe' } }
        function Read-PantheonRegistryFile { throw 'GitHub CLI sign-in expired. Run "gh auth login" to refresh the seat list.' }
        $noCacheErr = ''
        try { $null = Get-PantheonRegistry $ghDir $true } catch { $noCacheErr = $_.Exception.Message }
        Check 'Get-PantheonRegistry surfaces a clear gh auth login error when uncached and GitHub CLI token expired' (
            $noCacheErr -match 'gh auth login' -and $script:PantheonRegistryStatus -eq 'auth_expired') "$noCacheErr ($($script:PantheonRegistryStatus))"
        Write-PantheonCache (Join-Path $ghDir 'seat-registry.json') @{ seats = @($seats[0]) }
        $cachedFallback = @(Get-PantheonRegistry $ghDir $true)
        Check 'Get-PantheonRegistry keeps cached seats when gh token expires while flagging auth_expired for the UI' (
            $cachedFallback.Count -eq 1 -and $script:PantheonRegistryStatus -eq 'auth_expired' -and
            $script:PantheonRegistryMessage -match 'saved seat list.*gh auth login') "$($script:PantheonRegistryStatus): $($script:PantheonRegistryMessage)"
    } finally {
        $env:PANTHEON_REGISTRY_DIR = $saveReg; $env:PANTHEON_SEATS_FILE = $saveFile
    }
}
$failed = @($checks | Where-Object { -not $_.OK })
if ($filterPattern) { foreach ($check in @($checks | Where-Object { $_.OK })) { Write-Host "PASS $($check.Name)" } }
foreach ($check in $failed) { Write-Host "FAIL $($check.Name): $($check.Detail)" }
Write-Host ("PASS={0} FAIL={1}" -f ($checks.Count-$failed.Count), $failed.Count)
if ($failed.Count -gt 0) { exit 1 }
