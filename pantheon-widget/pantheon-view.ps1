# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
# The overview plugs into the family card. Seat details reuse its limit rows and burn-up renderer.
function Test-PantheonFresh {
    param($Seat, [double]$NowUnix)
    # Match pantheon-usage.ps1's 60 s future tolerance so slight clock skew between collecting machines
    # does not mark a collector-fresh reading stale in the overview, pill or alerts.
    return ($null -ne $Seat -and -not $Seat.stale -and $null -ne $Seat.weekly -and
        $null -ne $Seat.lastRead -and $Seat.lastRead -le ($NowUnix + 60) -and ($NowUnix - $Seat.lastRead) -le 1800)
}

$script:PantheonWholeTip = 'source reports whole percent'

function New-PantheonWindow {
    param($Used, $ResetUnix, $WindowSeconds, [bool]$WholePercent = $false)
    if ($null -eq $Used) { return $null }
    $reset = if ($null -ne $ResetUnix) { [DateTimeOffset]::FromUnixTimeSeconds([long]$ResetUnix).UtcDateTime }
    return @{ used = $Used; resets_at = $reset; window_seconds = $WindowSeconds; whole_percent = $WholePercent }
}

function Get-PantheonSamples {
    param($Seat, $History = $null, $Reset = $null)
    $list = if ($null -ne $History) { $History } else { $Seat.history }
    $r = if ($null -ne $Reset) { $Reset } else { $Seat.reset }
    $duration = if ($Seat.weeklySeconds) { $Seat.weeklySeconds } else { 604800 }
    foreach ($point in $list) {
        if ($null -ne $point.p -and $null -ne $point.t -and ($null -eq $r -or $point.t -ge ([long]$r - [long]$duration))) {
            @{ t = $point.t; u = $point.p; r = $r }
        }
    }
}

function Format-PantheonTime {
    param($Seconds, [string]$Format)
    if ($null -eq $Seconds) { return 'Unknown' }
    return [DateTimeOffset]::FromUnixTimeSeconds([long]$Seconds).LocalDateTime.ToString($Format, $script:Inv)
}

# Work from the reading's time, so a timer redraw cannot move the deadline. Compare instants before rounding:
# reaching the limit exactly at reset lasts the week. Localize only the clock, never the elapsed hours.
function Get-PantheonRunout {
    param($Used, $Rate, $Reset, [long]$Read, [long]$NowUnix, [bool]$Partial, [TimeZoneInfo]$Zone = $null)
    $result = @{ runsOut='—'; beforeReset='—'; warning=$false }
    if ($null -eq $Used -or ($null -ne $Reset -and $Reset -le $NowUnix)) { return $result }
    if ($Used -ge 100) {
        # The reading confirms exhaustion but does not say when it happened.
        $result.runsOut = 'used up'
        return $result
    }
    if ($null -eq $Reset -or $null -eq $Rate) { return $result }
    $mark = if ($Partial) { '~' } else { '' }
    $hoursLeft = ($Reset - $Read) / 3600.0
    if ($Rate -eq 0 -or (100.0 - $Used) / $Rate -ge $hoursLeft) {
        $result.runsOut = $mark + '✅ lasts to reset'
        return $result
    }
    $end = $Read + (100.0 - $Used) * 3600.0 / $Rate
    $tz = if ($null -ne $Zone) { $Zone } else { [TimeZoneInfo]::Local }
    $today = [TimeZoneInfo]::ConvertTime([DateTimeOffset]::FromUnixTimeSeconds($NowUnix), $tz)
    $when = [TimeZoneInfo]::ConvertTime([DateTimeOffset]::FromUnixTimeSeconds([long][Math]::Floor($end)), $tz)
    $format = if ($when.Date -eq $today.Date) { 'HH:mm' } else { 'ddd HH:mm' }
    $result.runsOut = $mark + $when.ToString($format, [Globalization.CultureInfo]::InvariantCulture)
    $hours = [Math]::Floor(($Reset - $end) / 3600.0)
    $gap = if ($hours -lt 1) { '<1 h' } else { '{0} d {1} h' -f [Math]::Floor($hours / 24), ($hours % 24) }
    $result.beforeReset = $mark + $gap
    $result.warning = $true
    return $result
}

function Format-PantheonForecastLine {
    param([string]$Span, $Rate, $Forecast, [bool]$Partial, [string]$Missing, [string]$Tool)
    $pace = if ($null -eq $Rate) { $Missing }
        elseif ($Tool -eq 'grok' -and $Rate -gt 0 -and $Rate -lt 1) { '<1%/h' }
        elseif ($Tool -eq 'grok') { (Format-QuotaPercent $Rate ([double]::PositiveInfinity)) + '/h' }
        elseif ($Rate -gt 0 -and [Math]::Round([double]$Rate, 2, [MidpointRounding]::AwayFromZero) -eq 0) { '<0.01%/h' }
        elseif ($Rate -gt 0 -and [double]$Rate -lt 0.095) { ([Math]::Round([double]$Rate, 2, [MidpointRounding]::AwayFromZero)).ToString('0.00', [Globalization.CultureInfo]::InvariantCulture) + '%/h' }
        else { ([Math]::Round([double]$Rate, 1, [MidpointRounding]::AwayFromZero)).ToString('0.0', [Globalization.CultureInfo]::InvariantCulture) + '%/h' }
    if ($Partial -and $null -ne $Rate) { $pace = '~' + $pace }
    $line = "Last $Span · $pace"
    if ($Forecast.runsOut -ne '—') { $line += ' → ' + $Forecast.runsOut }
    if ($Forecast.warning) { $line += ' · ' + $Forecast.beforeReset + ' early' }
    return $line
}

function Get-PantheonForecast {
    param($Seat, [bool]$Fresh, [long]$NowUnix, [TimeZoneInfo]$Zone = $null)
    $current = $Fresh -and $null -ne $Seat.weekly -and ($null -eq $Seat.reset -or $Seat.reset -gt $NowUnix)
    $used = if ($current) { $Seat.weekly }
    $short = if ($current) { $Seat.pace2h }
    $daily = if ($current) { $Seat.pace24h }
    $partial = $current -and $Seat.pace2hPartial
    $forecast = Get-PantheonRunout $used $short $Seat.reset $Seat.lastRead $NowUnix $partial $Zone
    $comparison = Get-PantheonRunout $used $daily $Seat.reset $Seat.lastRead $NowUnix $false $Zone
    $wholeNote = if ($current -and $Seat.weeklyWhole -and (Test-QuotaPercentDecimal $used)) { ([string][char]0x2248) + ' ' + $script:PantheonWholeTip }
    $missing = if (-not $Fresh -and $Seat.lastRead) { 'Stale' } elseif (-not $current -or $null -eq $Seat.reset) { 'Waiting' } else { 'No history' }
    $staleCause = if (-not $Fresh -and $Seat.PSObject.Properties['staleCause'] -and $Seat.staleCause) { [string]$Seat.staleCause } else { '' }
    $forecast.detail = @(
        if ($staleCause) { "Cause · $staleCause" }
        Format-PantheonForecastLine '2 h' $short $forecast $partial $missing $Seat.tool
        Format-PantheonForecastLine '24 h' $daily $comparison $false $missing $Seat.tool
        if ($partial) { '~ Less than 2 h of readings' }
        if ($wholeNote) { $wholeNote }
    ) -join [Environment]::NewLine
    if ($forecast.beforeReset -eq '—') {
        $forecast.beforeReset = if ($forecast.runsOut -like '*lasts to reset') { 'On track' }
            elseif ($forecast.runsOut -eq 'used up') { 'Time unknown' } else { $missing }
    }
    if ($forecast.runsOut -eq '—') { $forecast.runsOut = $missing }
    return $forecast
}

function New-PantheonAction {
    # A list row passes -Square: its bottom rule then runs straight to both ends (a rounded corner bends and thins it).
    param($Content, $Theme, [switch]$Square)
    $button = New-Object Windows.Controls.Button
    $key = if ($Square) { 'PantheonRowTemplate' } else { 'PantheonButtonTemplate' }
    if (-not (Get-Variable -Scope Script -Name $key -ValueOnly -ErrorAction SilentlyContinue)) {
        $radius = if ($Square) { '0' } else { '6' }
        Set-Variable -Scope Script -Name $key -Value (New-FromXaml (@'
<ControlTemplate TargetType="Button" xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <Border BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" Background="{TemplateBinding Background}" CornerRadius="RADIUS" Padding="{TemplateBinding Padding}" SnapsToDevicePixels="True">
    <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
  </Border>
  <ControlTemplate.Triggers>
    <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{DynamicResource PantheonHover}"/></Trigger>
  </ControlTemplate.Triggers>
</ControlTemplate>
'@).Replace('RADIUS', $radius))
    }
    $button.Template = Get-Variable -Scope Script -Name $key -ValueOnly; $button.Resources['PantheonHover'] = $Theme.headerTintB.PSObject.BaseObject
    $button.Content = $Content; $button.Cursor = 'Hand'; $button.HorizontalContentAlignment = 'Stretch'
    $button.BorderBrush = $Theme.lineB; $button.BorderThickness = '0,0,0,1'
    $button.Background = [Windows.Media.Brushes]::Transparent
    return $button
}

function Format-PantheonAge {
    param($Read, $Now)
    if ($null -eq $Read) { return 'No reading' }
    return (Format-Age ([DateTimeOffset]::FromUnixTimeSeconds([long]$Read).UtcDateTime) $Now)
}

# The system stats (HW) widget's look: its metric hues, one per account, and its rainbow rim. The cool HW hues come first
# (sky, teal, lime, indigo), HW's Pinned violet and rim cyan, then the warm amber and orange last, so a dot reads as a warning
# only with 7 seats or more; 8 seats never share one.
$script:PantheonHues = @('#38BDF8', '#2DD4BF', '#A3E635', '#A5B4FC', '#A78BFA', '#22D3EE', '#FBBF24', '#FB923C')
$script:PantheonRim = @('#22D3EE', '#38BDF8', '#2DD4BF', '#34D399', '#A3E635', '#FACC15', '#FB923C')

# Each account keeps its hue while readings change: hues go round in seat ID order, like the pill labels,
# so both pools of a shared seat share one.
function Get-PantheonHueMap {
    param($Rows)
    $map = @{}; $i = 0
    foreach ($id in @($Rows | Where-Object { $_ } | ForEach-Object { [string]$_.seatId } | Sort-Object -Unique)) {
        $map[$id] = $script:PantheonHues[$i % $script:PantheonHues.Count]; $i++
    }
    return $map
}

# A hue as text: as is on the dark theme, darkened by half on the light one (HW's label tint).
function Get-PantheonHueText {
    param([string]$Hex, [bool]$Dark)
    if ($Dark) { return $Hex }
    $v = [Convert]::ToInt32($Hex.TrimStart('#'), 16)
    return ('#{0:X2}{1:X2}{2:X2}' -f ((($v -shr 16) -band 255) -shr 1), ((($v -shr 8) -band 255) -shr 1), (($v -band 255) -shr 1))
}

function Get-PantheonFrame {
    param([string]$Theme)
    if ($script:PantheonFrame -and $script:PantheonFrame.name -eq $Theme) { return $script:PantheonFrame }
    $color = { param($hex) [Windows.Media.ColorConverter]::ConvertFromString($hex) }
    $gradient = { param($from, $to, $angle) $b = New-Object Windows.Media.LinearGradientBrush((& $color $from), (& $color $to), [double]$angle); $b.Freeze(); $b }
    $dark = $Theme -ne 'light'
    # HW's rim: cyan on the left through teal, green, lime and yellow to orange on the right, 1.5 DIP.
    $rim = New-Object Windows.Media.LinearGradientBrush
    $rim.StartPoint = '0,0'; $rim.EndPoint = '1,0'
    for ($i = 0; $i -lt $script:PantheonRim.Count; $i++) {
        $rim.GradientStops.Add((New-Object Windows.Media.GradientStop((& $color $script:PantheonRim[$i]), ($i / ($script:PantheonRim.Count - 1.0)))))
    }
    $rim.Freeze()
    $hues = @{}
    # A seat's overview dot and its pill label come from 1 hue: the dot in the bright HW hue, as on the HW card in both
    # themes, and the label in the same hue, darkened by half on the light theme (same hue angle, only darker).
    foreach ($hue in $script:PantheonHues) { $hues[$hue] = @{ dot = (Get-Brush $hue); text = (Get-Brush (Get-PantheonHueText $hue $dark)) } }
    $script:PantheonFrame = @{
        name = $Theme; rim = $rim; hues = $hues
        fg = (Get-Brush $(if ($dark) { '#F8FAFC' } else { '#111827' }))
        # The level ramp (DESIGN.md): green, amber, orange, red only for a reached limit. On the light card the
        # family's orange (#9A3412) reads as red and its amber (#92400E) as rust, so Pantheon uses clearer ones.
        green = (Get-Brush $(if ($dark) { '#34D399' } else { '#047857' }))
        amber = (Get-Brush $(if ($dark) { '#FBBF24' } else { '#8A5A00' }))
        orange = (Get-Brush $(if ($dark) { '#FB923C' } else { '#B34D00' }))
        red = (Get-Brush $(if ($dark) { '#F87171' } else { '#B91C1C' }))
        card = $(if ($dark) { & $gradient '#26263B' '#15151F' 90 } else { & $gradient '#FFFFFF' '#F3F5FB' 90 })
        pill = $(if ($dark) { & $gradient '#2A2A40' '#18182A' 90 } else { & $gradient '#FFFFFF' '#EEF1F8' 90 })
        mark = (& $gradient '#22D3EE' '#34D399' 45)
        rule = (Get-Brush $(if ($dark) { '#1AFFFFFF' } else { '#1F111827' }))
        divider = (Get-Brush $(if ($dark) { '#4DFFFFFF' } else { '#40111827' }))
        # The family's sub text (#A5ABC3 / #5B6478): the sub-line, column headers, chip, arrows, footer and dashes.
        sub = (Get-Brush $(if ($dark) { '#A5ABC3' } else { '#5B6478' }))
    }
    return $script:PantheonFrame
}

# A share used in the level ramp: green up to 50%, amber above 50%, orange above 75%, red only at 100%, when the
# limit is reached (a nearly full limit is orange). No reading is a muted dash.
function Get-PantheonLevel {
    param($Used)
    if ($null -eq $Used) { return 'gray' }
    if ([double]$Used -ge 100) { return 'red' }
    $level = Get-LevelKey (100.0 - [double]$Used)
    if ($level -eq 'red') { return 'orange' }
    return $level
}

# The text brush of a level, from Pantheon's ramp; muted for no reading.
function Get-PantheonLevelBrush {
    param([string]$Level, $T)
    $frame = Get-PantheonFrame $T.name
    switch ($Level) {
        'red' { return $frame.red }
        'orange' { return $frame.orange }
        'amber' { return $frame.amber }
        'green' { return $frame.green }
        'neutral' { return $frame.fg }
        default { return $frame.sub }
    }
}

# A score's band: green from 80, amber from 50, neutral text below (a low score is not an alarm, so never red).
function Get-PantheonScoreLevel {
    param($Score)
    if ($null -eq $Score -or $null -eq $Score.score) { return 'gray' }
    if ([double]$Score.score -ge 80) { return 'green' }
    if ([double]$Score.score -ge 50) { return 'amber' }
    return 'neutral'
}

# The family ring colour for a level, for the seat detail's chart line.
function Get-PantheonRingKey {
    param([string]$Level)
    if ($Level -in 'red', 'amber', 'orange', 'green') { return $Level }
    return 'gray'
}

# The pace word: red only when the limit is reached, amber when it runs fast or close, else muted text.
function Get-PantheonPaceBrush {
    param($Summary, $T)
    $frame = Get-PantheonFrame $T.name
    if ($Summary.status -eq 'Limit reached') { return $frame.red }
    if (Test-PantheonPaceRisk $Summary) { return $frame.amber }
    return $frame.sub
}

# The chart uses this widget's observations. Olympus calculates the separate 2 h and 24 h forecasts.
function Format-PantheonPaceBasis($Pace) {
    if ($Pace.basis -eq 'average') { return 'Week average' }
    if ($Pace.basis -eq 'recent') {
        $hours = ([double]$Pace.recent_span_h).ToString('0.#', [Globalization.CultureInfo]::InvariantCulture)
        return "$hours h average"
    }
    return 'Week pace'
}

# A fresh seat's weekly pace (Get-PaceSummary), shared by the overview's pace word and the pill's pace cue so the 2
# never disagree; $null for a stale or missing reading.
function Get-PantheonPace {
    param($Seat, $Now)
    if ($null -eq $Seat -or $script:CollectorFailure -or -not (Test-PantheonFresh $Seat (ConvertTo-Unix $Now))) { return $null }
    $duration = if ($Seat.weeklySeconds) { $Seat.weeklySeconds } elseif ($Seat.tool -ne 'grok') { 604800 }
    $window = New-PantheonWindow $Seat.weekly $Seat.reset $duration
    $pace = Get-PaceInfo $window @(Get-PantheonSamples $Seat) $Now
    $summary = Get-PaceSummary $pace $Now
    if ($summary) { $summary | Add-Member -NotePropertyName basisLabel -NotePropertyValue (Format-PantheonPaceBasis $pace) }
    return $summary
}

# Pace risk: the pace word is amber ("Too fast", "Cutting close") and the limit is not reached yet.
function Test-PantheonPaceRisk {
    param($Summary)
    return ($null -ne $Summary -and $Summary.status -ne 'Limit reached' -and $Summary.level -in 'red', 'amber')
}

function Set-PantheonNumber {
    # Bold digits of equal width, centred in their column, so the 3 columns sit evenly across the row.
    param($Block, [string]$Name)
    $Block.Name = $Name; $Block.TextAlignment = 'Center'; $Block.HorizontalAlignment = 'Center'; $Block.TextWrapping = 'NoWrap'
    [Windows.Documents.Typography]::SetNumeralAlignment($Block, [Windows.FontNumeralAlignment]::Tabular)
    return $Block
}

function New-PantheonPercent {
    # A share in its level colour; a zero share is the quietest value in its column, so muted, not a loud green.
    # Sources that only report whole integers get a small muted ≈ marker only when 2 decimals are displayed ([99, 100)).
    # When $LimitTag is set (e.g. "Fable" when Fable is more used than all models), render a crisp tag pill before the share.
    param($Used, $T, [double]$Size = 18, [bool]$WholePercent = $false, [string]$LimitTag = '', [string]$Missing = 'Waiting')
    $level = Get-PantheonLevel $Used
    $text = if ($null -ne $Used) { Format-UsedShare $Used } else { $Missing }
    if ($null -ne $Used -and [double]$Used -eq 0) { $level = 'gray' }
    $brush = Get-PantheonLevelBrush $level $T
    $showApprox = ($WholePercent -and (Test-QuotaPercentDecimal $Used))
    $showTag = ($LimitTag.Length -gt 0 -and $null -ne $Used)
    if ($showTag -or $showApprox) {
        $frame = Get-PantheonFrame $T.name
        $block = New-TextBlock '' $Size $brush 'Bold'
        if ($showTag) {
            $dark = $T.name -ne 'light'
            $badge = New-Object Windows.Controls.Border
            $badge.Name = 'LimitTag'
            $badge.CornerRadius = 4
            $badge.BorderThickness = '1'
            $badge.Padding = '5,1,5,1'
            $badge.Margin = '0,0,6,0'
            $badge.Background = Get-Brush $(if ($dark) { '#2622D3EE' } else { '#1F0284C7' })
            $badge.BorderBrush = Get-Brush $(if ($dark) { '#7A22D3EE' } else { '#660284C7' })
            $tagText = New-TextBlock $LimitTag ([Math]::Max(10.5, [Math]::Round($Size * 0.58, 1))) $frame.fg 'SemiBold'
            $tagText.TextWrapping = 'NoWrap'
            $badge.Child = $tagText
            $container = New-Object Windows.Documents.InlineUIContainer $badge
            $container.BaselineAlignment = 'Center'
            [void]$block.Inlines.Add($container)
        }
        [void]$block.Inlines.Add((New-Object Windows.Documents.Run $text))
        if ($showApprox) {
            $approx = New-Object Windows.Documents.Run (([string][char]0x2009) + [char]0x2248)
            $approx.FontSize = [Math]::Round($Size * 0.72, 1); $approx.Foreground = $frame.sub; $approx.FontWeight = 'Normal'
            [void]$block.Inlines.Add($approx)
            $block.ToolTip = $script:PantheonWholeTip
            [Windows.Automation.AutomationProperties]::SetHelpText($block, $script:PantheonWholeTip)
        }
        return $block
    }
    return (New-TextBlock $text $Size $brush 'Bold')
}

# A seat's 0-100 score for today in its band (green from 80, amber from 50, neutral below); no score is a muted
# label. The pill only shows weekly usage.
function New-PantheonScore {
    param($Score, $T, [double]$Size = 18)
    $text = if ($null -ne $Score -and $null -ne $Score.score) { [string]$Score.score } else { 'No score' }
    $brush = Get-PantheonLevelBrush (Get-PantheonScoreLevel $Score) $T
    $block = New-TextBlock $text $Size $brush 'Bold'
    $tip = if ($null -eq $Score) { 'No score for today' } elseif ($null -eq $Score.score) { 'No score data today' }
        else { "Score today $($Score.score) of 100" }
    if ($Score.weakestWhy) { $tip += " · Weakest: $($Score.weakestWhy)" }
    $block.ToolTip = $tip
    [Windows.Automation.AutomationProperties]::SetName($block, $tip)
    return $block
}

# A seat's weekly reset in the PC's local time ("Fri 09:51"), 16 DIP semibold in the neutral text colour (a time, not a
# level). An unknown or already passed reset shows Waiting.
function New-PantheonReset {
    param($Seat, $T, [double]$NowUnix, [double]$Size = 16)
    $known = $null -ne $Seat.reset -and [double]$Seat.reset -gt $NowUnix
    $frame = Get-PantheonFrame $T.name
    $text = if ($known) { Format-PantheonTime $Seat.reset 'ddd HH:mm' } else { 'Waiting' }
    $block = New-TextBlock $text $Size $(if ($known) { $frame.fg } else { $frame.sub }) 'SemiBold'
    $isFable = ([string]$Seat.activeLimit -eq 'fable')
    $prefix = if ($isFable) { 'Fable weekly limit' } else { 'Weekly limit' }
    $tip = if ($known) { "$prefix resets " + (Format-PantheonTime $Seat.reset 'dddd HH:mm') } else { 'Weekly reset unknown' }
    $block.ToolTip = $tip
    [Windows.Automation.AutomationProperties]::SetName($block, $tip)
    return $block
}

# Redeemable on-demand weekly resets: integer count ("1") in green bold when available, muted en-dash ("–") when
# none available, "not offered" for an unsupported vendor and "?" for an unreadable count. Tooltip carries expiry and source.
function Format-PantheonRedeemableResetDetail {
    param($Resets)
    $status = if ($null -ne $Resets -and $Resets.PSObject.Properties['status']) { [string]$Resets.status } else { 'unreadable' }
    $source = if ($null -ne $Resets -and $Resets.PSObject.Properties['source'] -and $Resets.source) { [string]$Resets.source } else { 'No source reported' }
    $count = if ($null -ne $Resets -and $Resets.PSObject.Properties['count'] -and $null -ne $Resets.count) { [int]$Resets.count } else { $null }
    $exp = if ($null -ne $Resets -and $Resets.PSObject.Properties['expiresAt'] -and $null -ne $Resets.expiresAt) { $Resets.expiresAt } else { $null }
    if ($status -eq 'available' -and $null -ne $count -and $count -ge 1) {
        $noun = if ($count -eq 1) { 'reset' } else { 'resets' }
        $line = "$count redeemable weekly $noun available"
        if ($null -ne $exp) { $line += ' · expires ' + (Format-PantheonTime $exp 'ddd MMM d HH:mm') }
        return "$line · Source: $source"
    }
    if ($status -eq 'available' -and $count -eq 0) {
        return "No redeemable weekly resets (0 left) · Source: $source"
    }
    if ($status -eq 'unsupported') {
        return "No redeemable weekly resets · Source: $source"
    }
    return "Redeemable resets cannot be read · Source: $source"
}

function Get-PantheonRedeemableResetParts {
    param($Resets)
    $status = if ($null -ne $Resets -and $Resets.PSObject.Properties['status']) { [string]$Resets.status } else { 'unreadable' }
    $source = if ($null -ne $Resets -and $Resets.PSObject.Properties['source'] -and $Resets.source) { [string]$Resets.source } else { 'No source reported' }
    $count = if ($null -ne $Resets -and $Resets.PSObject.Properties['count'] -and $null -ne $Resets.count) { [int]$Resets.count } else { $null }
    $exp = if ($null -ne $Resets -and $Resets.PSObject.Properties['expiresAt'] -and $null -ne $Resets.expiresAt) { $Resets.expiresAt } else { $null }
    if ($status -eq 'available' -and $null -ne $count -and $count -ge 1) {
        $summary = "$count available"
        if ($null -ne $exp) { $summary += ' · expires ' + (Format-PantheonTime $exp 'ddd MMM d HH:mm') }
        return @{ summary = $summary; source = "Source: $source"; available = $true }
    }
    if ($status -eq 'available' -and $count -eq 0) {
        return @{ summary = 'None (0 left)'; source = "Source: $source"; available = $false }
    }
    if ($status -eq 'unsupported') {
        return @{ summary = 'None (not offered by vendor)'; source = "Source: $source"; available = $false }
    }
    return @{ summary = 'Cannot be read'; source = "Source: $source"; available = $false }
}

function New-PantheonRedeemableReset {
    param($Resets, $T, [double]$Size = 16)
    $frame = Get-PantheonFrame $T.name
    $status = if ($null -ne $Resets -and $Resets.PSObject.Properties['status']) { [string]$Resets.status } else { 'unreadable' }
    $count = if ($null -ne $Resets -and $Resets.PSObject.Properties['count'] -and $null -ne $Resets.count) { [int]$Resets.count } else { $null }
    $tip = Format-PantheonRedeemableResetDetail $Resets
    if ($status -eq 'available' -and $null -ne $count -and $count -ge 1) {
        $block = New-TextBlock ([string]$count) $Size $frame.green 'Bold'
    } elseif ($status -eq 'unsupported') {
        $block = New-TextBlock 'not offered' $Size $frame.sub 'SemiBold'
    } elseif ($status -eq 'available' -and $count -eq 0) {
        $block = New-TextBlock ([string][char]0x2013) $Size $frame.sub 'Bold'
    } else {
        $block = New-TextBlock '?' $Size $frame.sub 'Bold'
    }
    $block.ToolTip = $tip
    [Windows.Automation.AutomationProperties]::SetName($block, $tip)
    [Windows.Automation.AutomationProperties]::SetHelpText($block, $tip)
    return $block
}

# The points of the weekly limit a seat used in the last 6 or 24 hours (whole numbers except [99, 100) cut to 2 decimals),
# 16 DIP bold in the neutral text colour: an amount, not how full the limit is, so never a level colour. A 0% is muted
# like the other quiet zeros; a span Olympus could not measure, or a row without a current reading, has a muted label whose
# tooltip says why, never a 0. Whole-percent sources carry ≈ only when 2 decimals are displayed ([99, 100)).
function New-PantheonRecentUse {
    param($Used, [string]$Note, [string]$Span, $T, [double]$Size = 16, [bool]$WholePercent = $false, [string]$Missing = 'No history')
    $frame = Get-PantheonFrame $T.name
    $known = $null -ne $Used
    $text = if ($known) { Format-QuotaPercent $Used ([double]::PositiveInfinity) } else { $Missing }
    $quiet = -not $known -or [double]$Used -eq 0
    $brush = if ($quiet) { $frame.sub } else { $frame.fg }
    $showWhole = $known -and $WholePercent -and (Test-QuotaPercentDecimal $Used ([double]::PositiveInfinity))
    if ($showWhole) {
        $block = New-TextBlock '' $Size $brush 'Bold'
        [void]$block.Inlines.Add((New-Object Windows.Documents.Run $text))
        $approx = New-Object Windows.Documents.Run (([string][char]0x2009) + [char]0x2248)
        $approx.FontSize = [Math]::Round($Size * 0.72, 1); $approx.Foreground = $frame.sub; $approx.FontWeight = 'Normal'
        [void]$block.Inlines.Add($approx)
    } else {
        $block = New-TextBlock $text $Size $brush 'Bold'
    }
    $tip = if ($known) {
        $base = "$text of the weekly limit used in the last $Span"
        if ($showWhole) { "$base · $script:PantheonWholeTip" } else { $base }
    } elseif ($Note) { $Note } else { "The use over the last $Span is unknown." }
    $block.ToolTip = $tip
    [Windows.Automation.AutomationProperties]::SetName($block, $tip)
    return $block
}

function Format-PantheonLost {
    param($Lost)
    if ($null -eq $Lost) { return 'No data' }
    # Decide on the rounded value: 0.05 rounds to 0.0 and would read "−0 pts".
    $rounded = [Math]::Round([double]$Lost, 1)
    if ($rounded -le 0) { return 'Full points' }
    return ('−' + $rounded.ToString('0.#', $script:Inv) + ' pts')
}

function Add-PantheonScoreDetail {
    param($HostPanel, $Score, $T)
    $box = New-Object Windows.Controls.Border
    $box.CornerRadius = 8; $box.BorderThickness = '1'; $box.BorderBrush = $T.lineB; $box.Background = $T.boxBgB
    $box.Padding = '12,8,12,10'; $box.Margin = '0,8,0,0'; $box.HorizontalAlignment = 'Left'; $box.Width = $script:ChartW
    $panel = New-Object Windows.Controls.StackPanel
    $heading = New-Object Windows.Controls.WrapPanel
    $title = New-TextBlock 'Score today' 15 $T.fgB 'SemiBold'
    $title.Margin = '0,0,10,0'; $title.VerticalAlignment = 'Center'
    [void]$heading.Children.Add($title); [void]$heading.Children.Add((New-PantheonScore $Score $T))
    [void]$panel.Children.Add($heading)
    if ($null -eq $Score) {
        [void]$panel.Children.Add((New-TextBlock 'Company Dashboard has no score for this seat today.' 14.7 $T.dimB))
    }
    $twoCol = $script:ChartW -ge 540 -and @($Score.parts).Count -ge 2
    $box.Padding = if ($twoCol) { '12,6,12,8' } else { '12,8,12,10' }
    $partsHost = if ($twoCol) {
        $g = New-Object Windows.Controls.Primitives.UniformGrid
        $g.Columns = 2; $g.Margin = '0,2,0,0'
        [void]$panel.Children.Add($g)
        $g
    } else { $panel }
    $partIdx = 0
    foreach ($part in $Score.parts) {
        $cell = if ($twoCol) {
            $sp = New-Object Windows.Controls.StackPanel
            $sp.Margin = if ($partIdx % 2 -eq 0) { '0,2,14,1' } else { '14,2,0,1' }
            $sp
        } else { $partsHost }
        $line = New-Object Windows.Controls.DockPanel
        $line.Margin = if ($twoCol) { '0' } else { '0,6,0,0' }
        $lostColor = if ($null -eq $part.lost) { $T.dimB } elseif ($part.lost -ge 5) { (Get-PantheonFrame $T.name).amber } else { $T.fgB }
        $points = New-TextBlock (Format-PantheonLost $part.lost) 14.7 $lostColor 'SemiBold'
        $points.Margin = '12,0,0,0'
        [Windows.Controls.DockPanel]::SetDock($points, 'Right')
        [void]$line.Children.Add($points)
        [void]$line.Children.Add((New-TextBlock $part.label 14.7 $T.fgB 'SemiBold'))
        [void]$cell.Children.Add($line)
        if ($part.why) {
            $whyBlock = New-TextBlock $part.why 14 $T.dimB
            if ($twoCol) { $whyBlock.TextWrapping = 'Wrap' }
            [void]$cell.Children.Add($whyBlock)
        }
        if ($twoCol) { [void]$partsHost.Children.Add($cell) }
        $partIdx++
    }
    $box.Child = $panel
    [void]$HostPanel.Children.Add($box)
}

# Each value column fits its header and its widest value. All rows use the same widths.
$script:PantheonColumnNames = @('ACCOUNT', 'WEEKLY', 'RESETS', 'LAST 6 H', 'LAST 24 H', 'RUNS OUT (2 H)', 'BEFORE RESET', '5-HOUR', 'SCORE', 'RESET CREDITS')
$script:PantheonNumberCount = $script:PantheonColumnNames.Count - 1
$script:PantheonColumns = @{ account = 430; numbers = @(1..$script:PantheonNumberCount | ForEach-Object { 100 }); arrow = 24 }

function Get-PantheonColumnWidths {
    param($Columns)
    return @(@($Columns.account) + $Columns.numbers + @($Columns.arrow))
}

function New-PantheonGrid {
    $grid = New-Object Windows.Controls.Grid
    foreach ($width in (Get-PantheonColumnWidths $script:PantheonColumns)) {
        $col = New-Object Windows.Controls.ColumnDefinition
        $col.Width = New-Object Windows.GridLength($width)
        [void]$grid.ColumnDefinitions.Add($col)
    }
    return $grid
}

# The most content may sit apart in the overview: from the account text to the Weekly block and between 2 adjacent
# number blocks, in screen pixels (#457).
$script:PantheonMaxGap = 160

# Space the value blocks cleanly: keep Account as narrow as the longest account name allows and give freed width
# to the other columns (Reset first), so no cell wraps or feels crowded.
function Get-PantheonColumns {
    param([double]$Identity, [double[]]$Numbers, [double]$Scale, [double]$Available, [double[]]$Headers)
    $room = 18.0 / $Scale
    $account = [Math]::Ceiling($Identity + $room)
    $blocks = @(for ($i = 0; $i -lt $Numbers.Count; $i++) {
        $w = [Math]::Ceiling([Math]::Max($Numbers[$i], $Headers[$i]))
        # Give the final Reset column priority minimum width so it never crowds against Score or the chevron.
        if ($i -eq $Numbers.Count - 1) { $w = [Math]::Max($w, 54) }
        $w
    })
    $content = ($blocks | Measure-Object -Sum).Sum
    $gap = 18.0
    $arrow = 28.0
    if (-not [double]::IsInfinity($Available)) {
        $roomPerValue = ($Available - $account - $content - $arrow) / $blocks.Count
        $gap = [Math]::Max($gap, [Math]::Min($roomPerValue, $script:PantheonMaxGap / $Scale))
    }
    $widths = @($blocks | ForEach-Object { $_ + $gap })
    $used = $account + $content + $blocks.Count * $gap
    if (-not [double]::IsInfinity($Available)) { $arrow = [Math]::Max($arrow, $Available - $used) }
    return @{ account = $account; blocks = $blocks; numbers = $widths; arrow = $arrow; width = $used + $arrow }
}

# Measure the overview's rows and header once. Size Account from Dot + longest Account name (not the wrapped sub-line).
function Measure-PantheonColumns {
    param($List)
    $inf = [Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity)
    $grids = @($List.Children | ForEach-Object { if ($_ -is [Windows.Controls.Button]) { $_.Content } elseif ($_ -is [Windows.Controls.Grid]) { $_ } })
    $n = $script:PantheonNumberCount
    $identity = 0.0; $numbers = @(for ($i = 0; $i -lt $n; $i++) { 0.0 }); $headers = @(for ($i = 0; $i -lt $n; $i++) { 0.0 })
    foreach ($grid in $grids) {
        $isRow = $grid.Parent -is [Windows.Controls.Button]
        foreach ($child in $grid.Children) {
            $index = [Windows.Controls.Grid]::GetColumn($child)
            if ($index -gt $n -or [Windows.Controls.Grid]::GetColumnSpan($child) -gt 1) { continue }
            if ($index -eq 0) {
                if ($isRow) {
                    $acct = [Windows.LogicalTreeHelper]::FindLogicalNode($child, 'Account')
                    if ($null -ne $acct) {
                        $acct.Measure($inf)
                        $identity = [Math]::Max($identity, 22.0 + $acct.DesiredSize.Width)
                    } else {
                        $child.Measure($inf)
                        $identity = [Math]::Max($identity, $child.DesiredSize.Width)
                    }
                } else {
                    $child.Measure($inf)
                    $identity = [Math]::Max($identity, 22.0 + $child.DesiredSize.Width)
                }
            } else {
                $child.Measure($inf)
                $w = $child.DesiredSize.Width
                if ($isRow) { $numbers[$index - 1] = [Math]::Max($numbers[$index - 1], $w) }
                else { $headers[$index - 1] = [Math]::Max($headers[$index - 1], $w) }
            }
        }
    }
    return @{ grids = $grids; identity = $identity; numbers = $numbers; headers = $headers }
}

# Give every row's grid the same columns and wrap the sub-line cleanly inside the narrow Account column.
function Set-PantheonColumns {
    param($Measured, [double]$Scale, [double]$Available)
    $numbers = $Measured.numbers
    $columns = Get-PantheonColumns $Measured.identity $numbers $Scale $Available $Measured.headers
    $script:PantheonColumns = $columns
    $subMax = [Math]::Max(80.0, $columns.account - 26.0)
    foreach ($grid in $Measured.grids) {
        $widths = Get-PantheonColumnWidths $columns
        for ($i = 0; $i -lt $widths.Count; $i++) { $grid.ColumnDefinitions[$i].Width = New-Object Windows.GridLength($widths[$i]) }
        foreach ($child in $grid.Children) {
            $index = [Windows.Controls.Grid]::GetColumn($child)
            if ($index -eq 0) {
                $detail = [Windows.LogicalTreeHelper]::FindLogicalNode($child, 'Detail')
                if ($null -ne $detail) { $detail.MaxWidth = $subMax }
                continue
            }
            if ($index -lt 1 -or $index -gt $numbers.Count) { continue }
            # Each column's numbers and its header share 1 right-aligned box (tabular digits line up by place),
            # centred in the column, so the header ends exactly on its numbers' right edge.
            $child.Width = $columns.blocks[$index - 1]
            $child.TextAlignment = 'Right'; $child.HorizontalAlignment = 'Center'; $child.Margin = '0'
        }
    }
    return $columns
}

# The overview's scale: from a 760 DIP card the list grows with the screen until its rows (about 54 DIP each) fill the
# card's height, from 1x up to 2.4x, so a large screen reads like the laptop and no empty band sits under the last row.
# Update-PantheonView then lowers it only when the columns' content would not fit the card's width.
function Get-PantheonScale {
    param([double]$Height, [int]$Rows)
    if ($Rows -lt 1) { return 1.0 }
    return [Math]::Max(1.0, [Math]::Min(2.4, ($Height - 32) / (130 + 64 * $Rows)))
}

function Set-PantheonScale {
    param([double]$Scale)
    $ui = $script:UI
    $script:PantheonScale = $Scale
    $ui.Card.Child.LayoutTransform = if ($Scale -ne 1.0) { New-Object Windows.Media.ScaleTransform($Scale, $Scale) } else { [Windows.Media.Transform]::Identity }
    # Keep scrolling content bounded even when the offscreen renderer measures with infinite height.
    $ui.Card.Child.MaxHeight = [Math]::Max(0, ($script:CardLayout.height - 32) / $Scale)
}

# Machine, then the pace word in its status colour and the reading's age, on 1 muted line (the weekly reset has its
# own column, #505); -Narrow breaks it before the age, so no line ends in a dangling separator.
function New-PantheonSubLine {
    param($Seat, $Summary, [string]$Read, $T, [double]$Size, [switch]$Narrow)
    $line = New-TextBlock '' $Size (Get-PantheonFrame $T.name).sub
    $line.Name = 'Detail'; $line.TextWrapping = 'Wrap'; $line.TextTrimming = 'None'
    $parts = New-Object System.Collections.ArrayList
    # On the wide Grok row the host list shares the subscription line, so 3 machine names
    # and a pace label cannot force the whole overview into the phone layout.
    if ($Seat.machine -and ($Narrow -or $Seat.tool -ne 'grok')) {
        [void]$parts.Add((New-Object Windows.Documents.Run([string]$Seat.machine)))
    }
    if ($Summary) {
        $paceText = if ($Seat.tool -eq 'grok' -and $Summary.basisLabel) { $Summary.basisLabel + ' · ' + $Summary.status } else { $Summary.status }
        $pace = New-Object Windows.Documents.Run([string]$paceText)
        $pace.Foreground = Get-PantheonPaceBrush $Summary $T
        [void]$parts.Add($pace)
    }
    [void]$parts.Add((New-Object Windows.Documents.Run($Read.Replace(' ', [string][char]0x00A0))))
    for ($i = 0; $i -lt $parts.Count; $i++) {
        $lineBreakAt = if ($Seat.tool -eq 'grok' -and $Summary -and $Seat.machine) { 1 } else { $parts.Count - 1 }
        if ($Narrow -and $i -eq $lineBreakAt -and $i) { $line.Inlines.Add((New-Object Windows.Documents.LineBreak)) }
        elseif ($i) { $line.Inlines.Add((New-Object Windows.Documents.Run(' · '))) }
        $line.Inlines.Add($parts[$i])
    }
    return $line
}

# Keep extra spending and purchased credit separate. An older snapshot can have a week but no subscription fields.
function Format-PantheonCents($Cents, [string]$Missing) {
    if ($null -eq $Cents) { return $Missing }
    return '$' + ([decimal]$Cents / 100).ToString('0.00', [Globalization.CultureInfo]::InvariantCulture)
}

function Get-PantheonSessionLabel($Seat) {
    $seconds = $Seat.sessionSeconds
    if (-not $seconds) { return $(if ($Seat.tool -eq 'grok') { 'Session' } else { '5-hour' }) }
    if ($seconds % 3600 -eq 0) { return "$($seconds / 3600)-hour" }
    return 'Session'
}

function New-PantheonSubscriptionLine($Seat, $T, [bool]$Narrow = $false, [bool]$ShowBalance = $false) {
    if ($Seat.tool -ne 'grok') { return }
    $plan = $Seat.subscription
    $missing = if ($null -eq $plan) { 'Waiting' } else { 'not offered' }
    $tier = if ($plan.plan) { $plan.plan } else { $missing }
    $seconds = $Seat.weeklySeconds
    $window = if (-not $seconds) { 'Waiting' } elseif ($seconds -eq 86400) { '1 day' } elseif ($seconds % 86400 -eq 0) { "$($seconds / 86400) days" }
        else { Format-Span ($seconds / 3600.0) }
    $extra = Format-PantheonCents $plan.extraUsedCents $missing
    $cap = Format-PantheonCents $plan.extraCapCents $missing
    $capLabel = if ($plan.capSource -eq 'owner') { 'Owner cap' } else { 'Cap' }
    if ($Narrow) {
        # Put the cap and its source on one line. The detail pairs the two dollar balances.
        $capLine = "$capLabel $cap"
        if ($ShowBalance) { $capLine += '  ·  Prepaid ' + (Format-PantheonCents $plan.prepaidCents $missing) }
        $content = @("Plan $tier  ·  Window $window", "Extra spend $extra", $capLine) -join [Environment]::NewLine
    } else {
        $content = "Plan $tier  ·  Window $window  ·  Extra spend $extra  ·  $capLabel $cap"
        if (-not $ShowBalance -and $Seat.machine) { $content += "  ·  $($Seat.machine)" }
    }
    $line = New-TextBlock $content 14 (Get-PantheonFrame $T.name).sub
    $line.Name = 'Subscription'
    return $line
}

function New-PantheonDot {
    param($Brush)
    $dot = New-Object Windows.Shapes.Ellipse
    $dot.Width = 10; $dot.Height = 10; $dot.Fill = $Brush; $dot.Name = 'Dot'
    $dot.VerticalAlignment = 'Top'; $dot.Margin = '0,7,12,0'
    [Windows.Controls.DockPanel]::SetDock($dot, 'Left')
    return $dot
}

function Add-PantheonCell {
    param($Grid, $Control, [int]$Index)
    $Control.VerticalAlignment = 'Center'
    [Windows.Controls.Grid]::SetColumn($Control, $Index)
    [void]$Grid.Children.Add($Control)
}

# A row without a fresh reading keeps its place and says since when and why, for every account and reading shape
# (an old share, a week that reset since, or a reading the collector could not take): "no fresh reading since Sat 18:27
# · week reset Sat 18:34 · <cause>", the cause left out only when none was reported. -Short (the overview row) leaves
# out Olympus's per-machine "no fresh reading from Chariot since …" list, which only repeats the time, so the row keeps
# its height; the row's tooltip and the seat detail keep the full text. A week that just reset under a reading that
# is not stale yet keeps "read 4m ago".
function Get-PantheonStaleText {
    param($Seat, $Now, [switch]$Short)
    $cause = if ($Seat.PSObject.Properties['staleCause'] -and $Seat.staleCause) { ([string]$Seat.staleCause).Trim() } else { '' }
    if ($null -eq $Seat.lastRead) { return $(if ($cause) { "no reading yet · $cause" } else { 'no reading yet' }) }
    $parts = @('no fresh reading since ' + (Format-PantheonTime $Seat.lastRead 'ddd HH:mm'))
    if ($null -ne $Seat.reset -and $Seat.reset -le (ConvertTo-Unix $Now)) {
        $parts += 'week reset ' + (Format-PantheonTime $Seat.reset 'ddd HH:mm')
    }
    foreach ($part in @($cause -split ' · ' | Where-Object { $_ })) {
        if (-not $Short -or $part -notlike 'no fresh reading*') { $parts += $part }
    }
    return ($parts -join ' · ')
}

function Add-PantheonRow {
    param($HostPanel, $Seat, $T, [bool]$Fresh, [bool]$Narrow, $Now, [double]$RowHeight, $Hue)
    $account = New-TextBlock $Seat.name 16 $T.fgB 'Bold'
    $account.Name = 'Account'; $account.TextWrapping = 'NoWrap'; $account.TextTrimming = 'CharacterEllipsis'
    $weeklyWhole = [bool]$Seat.weeklyWhole
    $fiveWhole = [bool]$Seat.fiveHourWhole
    $activeIsFable = ([string]$Seat.activeLimit -eq 'fable' -and $null -ne $Seat.weekly)
    $limitTag = if ($activeIsFable) { 'Fable' } else { '' }
    $weekly = Set-PantheonNumber (New-PantheonPercent $Seat.weekly $T 19 $weeklyWhole $limitTag) 'Weekly'
    if ($activeIsFable) {
        $fableTip = if ($null -ne $Seat.weeklyAll -and $null -ne $Seat.weeklyAll.used) {
            'Fable weekly limit (more used than all models: ' + (Format-UsedShare $Seat.weeklyAll.used) + ')'
        } else { 'Fable weekly limit' }
        if ($weekly.ToolTip) { $fableTip += ' · ' + [string]$weekly.ToolTip }
        $weekly.ToolTip = $fableTip
        [Windows.Automation.AutomationProperties]::SetHelpText($weekly, $fableTip)
    }
    $sessionMissing = if ($Seat.subscription.sessionOffered -is [bool] -and -not $Seat.subscription.sessionOffered) { 'not offered' }
        elseif (-not $Fresh -and $Seat.lastRead) { 'Stale' } else { 'Waiting' }
    $session = Set-PantheonNumber (New-PantheonPercent $Seat.fiveHour $T 16 $fiveWhole -Missing $sessionMissing) 'Session'
    $sessionLabel = Get-PantheonSessionLabel $Seat
    if ($null -ne $Seat.fiveHour -and $Seat.sessionSeconds) {
        $tip = 'Session window ' + (Format-Span ($Seat.sessionSeconds / 3600.0))
        if ($Seat.sessionReset) { $tip += ' · resets ' + (Format-PantheonTime $Seat.sessionReset 'ddd HH:mm') }
        if ($session.ToolTip) { $tip += ' · ' + $session.ToolTip }
        $session.ToolTip = $tip
    }
    $score = Set-PantheonNumber (New-PantheonScore $Seat.score $T 16) 'Score'
    $redeemableReset = Set-PantheonNumber (New-PantheonRedeemableReset $Seat.redeemableResets $T 16) 'RedeemableReset'
    $staleCause = if (-not $Fresh -and $Seat.PSObject.Properties['staleCause'] -and $Seat.staleCause) { [string]$Seat.staleCause } else { '' }
    $readTip = ''
    $read = 'read ' + (Format-PantheonAge $Seat.lastRead $Now)
    if ($null -eq $Seat.lastRead) { $read = if ($staleCause) { "no reading yet · $staleCause" } else { 'no reading yet' } }
    elseif (-not $Fresh -and ($null -ne $Seat.weekly -or $Seat.stale)) { $read = Get-PantheonStaleText $Seat $Now -Short; $readTip = Get-PantheonStaleText $Seat $Now }
    $summary = if ($Fresh) { Get-PantheonPace $Seat $Now }
    $reset = Set-PantheonNumber (New-PantheonReset $Seat $T (ConvertTo-Unix $Now)) 'Reset'
    # Recent use belongs to a current reading of a running week. Stale rows explain the gap.
    $current = $Fresh -and $null -ne $Seat.weekly
    $staleNote = if ($staleCause) { "Stale: $staleCause." } else { 'No current reading, so the recent use is unknown.' }
    $historyMissing = if ($current) { 'No history' } elseif ($Seat.lastRead) { 'Stale' } else { 'Waiting' }
    $last6 = Set-PantheonNumber (New-PantheonRecentUse $(if ($current) { $Seat.last6h }) $(if ($current) { $Seat.last6hNote } else { $staleNote }) '6 hours' $T 16 $weeklyWhole $historyMissing) 'Last6h'
    $last24 = Set-PantheonNumber (New-PantheonRecentUse $(if ($current) { $Seat.last24h }) $(if ($current) { $Seat.last24hNote } else { $staleNote }) '24 hours' $T 16 $weeklyWhole $historyMissing) 'Last24h'
    $forecast = Get-PantheonForecast $Seat $Fresh (ConvertTo-Unix $Now)
    $frame = Get-PantheonFrame $T.name
    $runBrush = if ($forecast.runsOut -in 'Stale','Waiting','No history') { $frame.sub } else { $frame.fg }
    $leadBrush = if ($forecast.warning) { $frame.amber } else { $frame.sub }
    $runsOut = Set-PantheonNumber (New-TextBlock $forecast.runsOut 16 $runBrush 'SemiBold') 'RunsOut'
    $beforeReset = Set-PantheonNumber (New-TextBlock $forecast.beforeReset 16 $leadBrush 'SemiBold') 'BeforeReset'
    foreach ($cell in $runsOut, $beforeReset) {
        $cell.ToolTip = $forecast.detail
        [Windows.Automation.AutomationProperties]::SetHelpText($cell, $forecast.detail)
    }
    $dot = New-PantheonDot $Hue.dot
    $identity = New-Object Windows.Controls.StackPanel
    $identity.Name = 'Identity'
    $sub = New-PantheonSubLine $Seat $summary $read $T $(if ($Narrow) { 14 } else { 14.7 }) -Narrow:$Narrow
    $sub.Margin = '0,2,0,0'
    if ($readTip -and $readTip -ne $read) { $sub.ToolTip = $readTip; [Windows.Automation.AutomationProperties]::SetHelpText($sub, $readTip) }
    $subscriptionLine = New-PantheonSubscriptionLine $Seat $T $Narrow
    if ($Narrow) {
        # Keep the share on the name line and give the metrics the full width underneath.
        $account.TextWrapping = 'Wrap'; $account.TextTrimming = 'None'
        $nameLine = New-Object Windows.Controls.DockPanel
        $weekly.VerticalAlignment = 'Top'; $weekly.Margin = '6,-2,0,0'
        [Windows.Controls.DockPanel]::SetDock($weekly, 'Right')
        $weeklyLabel = New-TextBlock 'Weekly' 14 $T.dimB
        $weeklyLabel.VerticalAlignment = 'Top'; $weeklyLabel.Margin = '8,3,0,0'
        [Windows.Controls.DockPanel]::SetDock($weeklyLabel, 'Right')
        [void]$nameLine.Children.Add($weekly); [void]$nameLine.Children.Add($weeklyLabel)
        [void]$nameLine.Children.Add($account)
        [void]$identity.Children.Add($nameLine)
        $metrics = New-Object Windows.Controls.WrapPanel
        $metrics.Margin = '0,2,0,0'
        foreach ($metric in @(@('Resets', $reset, $false), @('Score', $score, $false), @('Last 6 h', $last6, $false), @('24 h', $last24, $true), @('Runs out (2 h pace)', $runsOut, $false), @('Before reset', $beforeReset, $false), @($sessionLabel, $session, $false), @('Reset credits', $redeemableReset, $false))) {
            # Each label stays with its value when the line wraps; the last 24 hours stay beside the last 6.
            if (-not $metric[2]) {
                $pair = New-Object Windows.Controls.StackPanel
                $pair.Orientation = 'Horizontal'; $pair.Margin = '0,1,10,1'
                [void]$metrics.Children.Add($pair)
            }
            $label = New-TextBlock $metric[0] 14 $T.dimB
            $label.VerticalAlignment = 'Center'; $label.Margin = if ($metric[2]) { '8,0,4,0' } else { '0,0,4,0' }
            $metric[1].FontSize = 14; $metric[1].VerticalAlignment = 'Center'; $metric[1].Margin = '0'
            if ($metric[0] -ne 'Score' -or $metric[1].Text -ne 'No score') { [void]$pair.Children.Add($label) }
            [void]$pair.Children.Add($metric[1])
        }
        [void]$identity.Children.Add($metrics)
        if ($subscriptionLine) { $subscriptionLine.Margin = '0,3,0,2'; [void]$identity.Children.Add($subscriptionLine) }
        $sub.TextWrapping = 'Wrap'
        [void]$identity.Children.Add($sub)
        $body = New-Object Windows.Controls.DockPanel
        [void]$body.Children.Add($dot); [void]$body.Children.Add($identity)
    } else {
        [void]$identity.Children.Add($account)
        [void]$identity.Children.Add($sub)
        $who = New-Object Windows.Controls.DockPanel
        $who.Name = 'Who'
        [void]$who.Children.Add($dot); [void]$who.Children.Add($identity)
        $body = New-PantheonGrid
        Add-PantheonCell $body $who 0
        $i = 1
        foreach ($value in $weekly, $reset, $last6, $last24, $runsOut, $beforeReset, $session, $score, $redeemableReset) { Add-PantheonCell $body $value $i; $i++ }
        # The arrow sits right beside the Reset column, its right edge in line with the header chip.
        $arrow = New-TextBlock '›' 24 (Get-PantheonFrame $T.name).sub
        $arrow.Name = 'Arrow'; $arrow.HorizontalAlignment = 'Right'
        Add-PantheonCell $body $arrow $i
        if ($subscriptionLine) {
            # This line describes the seat. Spanning the row keeps it from widening the Account column.
            foreach ($height in 'Auto','Auto') {
                $band = New-Object Windows.Controls.RowDefinition
                $band.Height = $height
                [void]$body.RowDefinitions.Add($band)
            }
            [Windows.Controls.Grid]::SetColumnSpan($subscriptionLine, $body.ColumnDefinitions.Count)
            [Windows.Controls.Grid]::SetRow($subscriptionLine, 1)
            $subscriptionLine.Margin = '22,2,0,6'
            [void]$body.Children.Add($subscriptionLine)
            $RowHeight = [Math]::Max(74, $RowHeight)
        }
    }
    $row = New-PantheonAction $body $T -Square
    $row.BorderBrush = (Get-PantheonFrame $T.name).rule
    $row.Padding = if ($Narrow) { '4,6,4,6' } else { '4,0,8,0' }
    $row.MinHeight = if ($Narrow) { 0 } else { $RowHeight }
    $row.Tag = $Seat.id
    [Windows.Automation.AutomationProperties]::SetName($row, "Open details for $($Seat.name)")
    $row.add_Click({ param($sender, $e) $script:PantheonSelected = [string]$sender.Tag; Update-View; $e.Handled = $true })
    if ($HostPanel -is [Windows.Controls.Grid]) {
        # One star row per seat: the rows share the list's height, so the last one meets the footer.
        $slot = New-Object Windows.Controls.RowDefinition
        if ($Narrow) { $slot.Height = 'Auto' }
        else { $slot.Height = New-Object Windows.GridLength(1, 'Star'); $slot.MinHeight = $RowHeight; $slot.MaxHeight = 92 }
        [void]$HostPanel.RowDefinitions.Add($slot)
        [Windows.Controls.Grid]::SetRow($row, $HostPanel.RowDefinitions.Count - 1)
    }
    [void]$HostPanel.Children.Add($row)
}

function Show-PantheonTokenDialog {
    param([ValidateSet('olympus','scores')][string]$Kind = 'olympus')
    # A separate, activatable window accepts a paste while the taskbar card stays non-activating.
    $dialog = New-FromXaml @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="Set Olympus token" Width="420" SizeToContent="Height" WindowStartupLocation="CenterScreen" ResizeMode="NoResize" Topmost="True" FontFamily="Segoe UI">
  <StackPanel Margin="20">
    <TextBlock x:Name="Heading" Text="Read-only Olympus token" FontSize="17" FontWeight="SemiBold"/>
    <TextBlock x:Name="Help" Margin="0,8" TextWrapping="Wrap" Text="Paste a token with olympus.read access. Windows encrypts it for your account."/>
    <PasswordBox x:Name="Token" Padding="6"/>
    <TextBlock x:Name="Message" TextWrapping="Wrap" Margin="0,5"/>
    <Button x:Name="Save" Content="Save token" HorizontalAlignment="Right" Padding="12,5"/>
  </StackPanel>
</Window>
'@
    if ($Kind -eq 'scores') {
        $dialog.Title = 'Set dashboard score token'
        $dialog.FindName('Heading').Text = 'Company Dashboard score token'
        $dialog.FindName('Help').Text = 'Paste the token that reads today''s seat scores from Company Dashboard. Windows encrypts it for your account.'
    }
    $dialog.Tag = $Kind
    $dialog.FindName('Save').add_Click({
        param($sender, $e)
        $win = [Windows.Window]::GetWindow($sender)
        $box = $win.FindName('Token')
        if ($box.SecurePassword.Length -eq 0) { $win.FindName('Message').Text = 'Paste the read-only token first.'; return }
        try {
            . (Join-Path $PSScriptRoot 'pantheon-credentials.ps1')
            Save-PantheonToken -Token $box.SecurePassword -Kind ([string]$win.Tag)
            $box.Clear(); $win.DialogResult = $true
        } catch { $win.FindName('Message').Text = 'Windows could not save the token. Try again.' }
    })
    $dialog.add_ContentRendered({ param($sender,$e) [void]$sender.FindName('Token').Focus() })
    if ($dialog.ShowDialog()) { Reset-Refresh; Start-Refresh $true }
}

function Add-PantheonUnavailableLimitRow {
    # Matches Add-LimitRow's layout (no progress bar) when a limit (e.g. Fable) is not returned by the provider.
    param([string]$Label, [string]$Reason, $Theme)
    $frame = Get-PantheonFrame $Theme.name
    $panel = New-Object Windows.Controls.StackPanel
    $panel.Name = 'UnavailableLimitRow'
    $panel.Margin = '0,10,0,2'
    $head = New-Object Windows.Controls.DockPanel
    $head.LastChildFill = $true
    $chip = New-Object Windows.Controls.Border
    $chip.CornerRadius = 11; $chip.Padding = '10,2,10,3'; $chip.VerticalAlignment = 'Center'; $chip.Margin = '10,0,0,0'
    $chip.Background = $Theme.boxBgB; $chip.BorderBrush = $Theme.lineB; $chip.BorderThickness = '1'
    $chipText = New-TextBlock 'Not available' 14.7 $frame.sub 'SemiBold'
    $chipText.TextWrapping = 'NoWrap'
    $chip.Child = $chipText
    [Windows.Controls.DockPanel]::SetDock($chip, 'Right')
    $title = New-TextBlock $Label 16 $Theme.fgB 'SemiBold'
    $title.TextWrapping = 'NoWrap'; $title.TextTrimming = 'CharacterEllipsis'; $title.VerticalAlignment = 'Center'
    [void]$head.Children.Add($chip); [void]$head.Children.Add($title)
    [void]$panel.Children.Add($head)
    if ($Reason) {
        $foot = New-Object Windows.Controls.DockPanel
        $foot.Margin = '0,7,0,0'
        $note = New-TextBlock $Reason 14.7 $Theme.dimB
        $note.TextWrapping = 'Wrap'; $note.TextTrimming = 'None'
        [void]$foot.Children.Add($note)
        [void]$panel.Children.Add($foot)
    }
    [void]$script:UI.Rows.Children.Add($panel)
}

function Reset-PantheonMeasure {
    # Invalidates both logical and visual subtrees (including ScrollViewer's ScrollContentPresenter) and ancestors.
    $root = $script:UI.Card.Child
    $seen = New-Object 'System.Collections.Generic.HashSet[object]'
    $stack = New-Object System.Collections.Stack
    $stack.Push($root)
    while ($stack.Count -gt 0) {
        $e = $stack.Pop()
        if ($null -eq $e -or -not $seen.Add($e)) { continue }
        if ($e -is [Windows.UIElement]) { $e.InvalidateMeasure(); $e.InvalidateArrange() }
        if ($e -is [Windows.Media.Visual]) {
            for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($e); $i++) {
                $stack.Push([Windows.Media.VisualTreeHelper]::GetChild($e, $i))
            }
        }
        if ($e -is [Windows.DependencyObject]) {
            foreach ($child in [Windows.LogicalTreeHelper]::GetChildren($e)) {
                if ($child -is [Windows.DependencyObject]) { $stack.Push($child) }
            }
        }
    }
    if ($root -is [Windows.Media.Visual]) {
        for ($up = [Windows.Media.VisualTreeHelper]::GetParent($root); $null -ne $up; $up = [Windows.Media.VisualTreeHelper]::GetParent($up)) {
            if ($up -is [Windows.UIElement]) { $up.InvalidateMeasure(); $up.InvalidateArrange() }
        }
    }
}

function Measure-PantheonDetailTree {
    # Invalidates the full subtree and measures from Card.Child at exact scaled inner bounds so dark (first pass) and light match.
    param([double]$Width, [double]$Height, [double]$Scale = 1.0)
    Reset-PantheonMeasure
    $script:UI.Card.Child.Measure([Windows.Size]::new($Width * $Scale, $Height * $Scale))
}

function Show-PantheonDetail {
    param($Seat, $T, [bool]$Fresh, $Now)
    $ui = $script:UI
    $ui.PantheonDetailScroll.Visibility = 'Visible'
    $narrow = $script:CardLayout.width -lt 550
    $ui.PantheonHeader.Margin = if ($narrow) { '0,4,0,2' } else { '0,8,0,8' }
    $ui.PantheonDetailScroll.VerticalScrollBarVisibility = 'Auto'
    $ui.PaceGrid.Visibility = if ($narrow) { 'Collapsed' } else { 'Visible' }
    $ui.RightCol.Margin = '0,4,0,0'
    $ui.CardHero.Margin = if ($narrow) { '0,-4,0,0' } else { '0' }
    $ui.CardHeroLabel.Margin = if ($narrow) { '8,0,0,6' } else { '10,0,0,11' }
    $ui.ChartLegend.Margin = if ($narrow) { '0,18,0,0' } else { '0' }
    $ui.ChartPanel.Margin = if ($narrow) { '0,0,0,8' } else { '0,14,0,0' }
    $ui.ChartReset.Margin = if ($narrow) { '0,2,0,0' } else { '0,8,0,0' }
    $ui.Divider.Margin = if ($narrow) { '0,8,0,0' } else { '0,14,0,0' }
    $ui.ChartLegend.HorizontalAlignment = if ($narrow) { 'Left' } else { 'Right' }
    $scale = if ($script:PantheonScale -gt 0) { [double]$script:PantheonScale } else { 1.0 }
    $padW = if ($narrow) { 35.0 } else { 43.0 }
    $padH = if ($narrow) { 29.0 } else { 43.0 }
    $innerWidth = [Math]::Floor([Math]::Min($ui.Card.Child.MaxWidth, ($script:CardLayout.width - $padW) / $scale))
    $innerHeight = [Math]::Floor(($script:CardLayout.height - $padH) / $scale)
    $script:ChartW = if ($script:CardLayout.columns -eq 2) { [Math]::Floor(($innerWidth - 28) / 2) }
        elseif ($narrow) { $innerWidth - 10 } else { $innerWidth }
    $ui.ChartReset.Width = $script:ChartW
    # Let both columns fill their full column width so Score, PaceBox, Limits, and Chart share crisp 28-DIP gutters (#576, #572).
    $ui.Rows.Columns = 1
    $ui.Rows.MaxWidth = [double]::PositiveInfinity; $ui.Rows.HorizontalAlignment = 'Left'
    $ui.Rows.Width = $script:ChartW
    $ui.PaceBox.MaxWidth = [double]::PositiveInfinity; $ui.PaceBox.HorizontalAlignment = 'Left'
    $ui.PaceBox.Width = $script:ChartW
    $ui.Chart.Width = $script:ChartW - 2; $ui.ChartDays.Width = $script:ChartW
    $chartIndex = if ($narrow) { 0 } else { 2 }
    if ($ui.RightCol.Children.IndexOf($ui.ChartPanel) -ne $chartIndex) {
        $ui.RightCol.Children.Remove($ui.ChartPanel); $ui.RightCol.Children.Insert($chartIndex,$ui.ChartPanel)
    }
    $ui.Columns.Visibility = 'Visible'; $ui.CardTitle.Text = "Pantheon · $($Seat.name)"
    $level = Get-PantheonLevel $Seat.weekly
    $heroSize = if ($script:CardLayout.width -lt 550) { 34 } else { 56 }
    $ui.CardHero.Foreground = Get-PantheonLevelBrush $level $T; $ui.CardHero.FontSize = $heroSize
    $ui.CardHero.Inlines.Clear()
    if ($null -eq $Seat.weekly) {
        $ui.CardHero.Text = 'Waiting'
        $ui.CardHero.ToolTip = $null
    } elseif ([bool]$Seat.weeklyWhole -and (Test-QuotaPercentDecimal $Seat.weekly)) {
        $frame = Get-PantheonFrame $T.name
        [void]$ui.CardHero.Inlines.Add((New-Object Windows.Documents.Run (Format-UsedShare $Seat.weekly)))
        $heroApprox = New-Object Windows.Documents.Run (([string][char]0x2009) + [char]0x2248)
        $heroApprox.FontSize = [Math]::Round($heroSize * 0.48, 1); $heroApprox.Foreground = $frame.sub; $heroApprox.FontWeight = 'Normal'
        [void]$ui.CardHero.Inlines.Add($heroApprox)
        $ui.CardHero.ToolTip = $script:PantheonWholeTip
        [Windows.Automation.AutomationProperties]::SetHelpText($ui.CardHero, $script:PantheonWholeTip)
    } else {
        $ui.CardHero.Text = Format-UsedShare $Seat.weekly
        $ui.CardHero.ToolTip = $null
    }
    $ring = Get-PantheonRingKey $level
    $isFableHero = ([string]$Seat.activeLimit -eq 'fable' -and $null -ne $Seat.weekly)
    $ui.CardHeroLabel.Text = if ($Fresh) {
        if ($isFableHero) { 'used this week · Fable' } else { 'used this week' }
    } elseif ($null -ne $Seat.weekly) {
        if ($isFableHero) { 'last weekly reading · Fable' } else { 'last weekly reading' }
    } else { 'No weekly reading' }
    $ui.HeroVerdict.Visibility = 'Collapsed'
    $stamp = if ($null -ne $Seat.lastRead) { 'Last read ' + (Format-PantheonAge $Seat.lastRead $Now) + ' · ' + (Format-PantheonTime $Seat.lastRead 'ddd HH:mm') } else { 'No reading yet' }
    if ($narrow) {
        $meta = New-TextBlock '' 14.5 $T.dimB
        $mRun = New-Object Windows.Documents.Run ([string]$Seat.machine)
        $mRun.Foreground = $T.fgB; $mRun.FontWeight = 'SemiBold'
        [void]$meta.Inlines.Add($mRun)
        [void]$meta.Inlines.Add((New-Object Windows.Documents.Run (" · $stamp")))
        [void]$ui.HeroLines.Children.Add($meta)
    } else {
        [void]$ui.HeroLines.Children.Add((New-TextBlock $Seat.machine 17 $T.fgB 'SemiBold'))
        [void]$ui.HeroLines.Children.Add((New-TextBlock $stamp 15 $T.dimB))
    }
    if (-not $Fresh) {
        $causeText = if ($Seat.PSObject.Properties['staleCause'] -and $Seat.staleCause) { [string]$Seat.staleCause } else { 'No current reading from collector' }
        $staleBlock = New-TextBlock $causeText 14.7 (Get-PantheonFrame $T.name).amber 'SemiBold'
        $staleBlock.Name = 'StaleCause'
        $staleBlock.TextWrapping = 'Wrap'
        $staleBlock.MaxWidth = $script:ChartW
        $staleBlock.Margin = '0,4,0,2'
        [void]$ui.HeroLines.Children.Add($staleBlock)
    }
    $subscriptionLine = New-PantheonSubscriptionLine $Seat $T $narrow $true
    if ($subscriptionLine) {
        $subscriptionLine.Margin = '0,6,0,2'
        [void]$ui.HeroLines.Children.Add($subscriptionLine)
        $missing = if ($Seat.subscription) { 'not offered' } else { 'Waiting' }
        $balance = Format-PantheonCents $Seat.subscription.prepaidCents $missing
        if (-not $narrow) { [void]$ui.HeroLines.Children.Add((New-TextBlock "Prepaid balance $balance" 14 $T.dimB)) }
        $unsupportedPair = $narrow -and ($Seat.subscription.sessionOffered -is [bool]) -and -not $Seat.subscription.sessionOffered -and
            $null -eq $Seat.fiveHour -and $Seat.redeemableResets.status -eq 'unsupported'
        if ($unsupportedPair) {
            $limits = New-TextBlock 'Session and reset credits not offered' 14 $T.dimB
            $limits.ToolTip = $Seat.redeemableResets.source
            [Windows.Automation.AutomationProperties]::SetHelpText($limits, $limits.ToolTip)
            [void]$ui.HeroLines.Children.Add($limits)
        } elseif ($null -eq $Seat.fiveHour) {
            $status = if ($Seat.subscription.sessionOffered -is [bool] -and -not $Seat.subscription.sessionOffered) { 'not offered' } elseif (-not $Fresh -and $Seat.lastRead) { 'Stale' } else { 'Waiting' }
            [void]$ui.HeroLines.Children.Add((New-TextBlock "Session limit $status" 14 $T.dimB))
        }
    }
    $forecast = Get-PantheonForecast $Seat $Fresh (ConvertTo-Unix $Now)
    $caption = New-TextBlock 'If recent use continues · local time' 16 $T.fgB 'SemiBold'
    $caption.Name = 'ForecastCaption'
    $caption.Margin = if ($narrow) { '0,4,0,1' } else { '0,6,0,2' }
    [void]$ui.HeroLines.Children.Add($caption)
    $detail = New-TextBlock $forecast.detail 16 $T.fgB
    $detail.Name = 'ForecastDetail'; $detail.Margin = '0,0,0,2'
    if ($narrow) { $detail.HorizontalAlignment = 'Left'; $detail.MaxWidth = [Math]::Min(165, $script:ChartW) }
    [void]$ui.HeroLines.Children.Add($detail)
    $rrParts = Get-PantheonRedeemableResetParts $Seat.redeemableResets
    $rrColW = if ($narrow) { $innerWidth - 9 } else { $script:ChartW }
    $rrPanel = New-Object Windows.Controls.StackPanel
    $rrPanel.HorizontalAlignment = 'Left'; $rrPanel.MaxWidth = $rrColW
    $rrPanel.Margin = if ($narrow) { '0,2,0,2' } else { '0,2,0,4' }
    $rrHead = New-TextBlock '' 14.7 $T.fgB
    $rrHead.TextWrapping = 'Wrap'; $rrHead.MaxWidth = $rrColW
    $rrLabelRun = New-Object Windows.Documents.Run 'Redeemable reset: '
    $rrLabelRun.FontWeight = 'SemiBold'
    $rrValRun = New-Object Windows.Documents.Run $rrParts.summary
    if ($rrParts.available) { $rrValRun.Foreground = (Get-PantheonFrame $T.name).green; $rrValRun.FontWeight = 'Bold' }
    [void]$rrHead.Inlines.Add($rrLabelRun); [void]$rrHead.Inlines.Add($rrValRun)
    [void]$rrPanel.Children.Add($rrHead)
    $resetDetail = New-TextBlock $rrParts.source 14 $T.dimB
    $resetDetail.Name = 'RedeemableResetDetail'; $resetDetail.MaxWidth = $rrColW; $resetDetail.Margin = '0,1,0,0'
    [void]$rrPanel.Children.Add($resetDetail)
    if (-not $unsupportedPair) { [void]$ui.HeroLines.Children.Add($rrPanel) }
    # Keep the forecast and its chart together on a phone. The score follows the limits there.
    if (-not $ui.PantheonScoreHost) {
        $ui.PantheonScoreHost = New-Object Windows.Controls.StackPanel
        [void]$ui.RightCol.Children.Add($ui.PantheonScoreHost)
    }
    $ui.PantheonScoreHost.Children.Clear()
    if ($script:PantheonScoresStatus -eq 'ok') {
        $scoreHost = if ($narrow) { $ui.PantheonScoreHost } else { $ui.HeroLines }
        Add-PantheonScoreDetail $scoreHost $Seat.score $T
    }
    $isClaude = ([string]$Seat.tool -eq 'claude')
    if ($null -eq $Seat.weekly -and -not $isClaude) {
        # No current share (Grok, Codex or Antigravity): the limits list still names the weekly limit and why it is empty.
        $why = if ($null -ne $Seat.lastRead -or ($Seat.PSObject.Properties['staleCause'] -and $Seat.staleCause)) { Get-PantheonStaleText $Seat $Now } else { 'No reading yet' }
        Add-PantheonUnavailableLimitRow 'Weekly limit' $why $T
        $ui.LimitsHeader.Visibility = 'Visible'
        $ui.LimitsNote.Text = ''
        return
    }
    $weekSeconds = if ($Seat.weeklySeconds) { $Seat.weeklySeconds } elseif ($Seat.tool -ne 'grok') { 604800 }
    $sessionSeconds = if ($Seat.sessionSeconds) { $Seat.sessionSeconds } elseif ($Seat.tool -ne 'grok') { 18000 }
    $weekly = New-PantheonWindow $Seat.weekly $Seat.reset $weekSeconds ([bool]$Seat.weeklyWhole)
    $session = New-PantheonWindow $Seat.fiveHour $Seat.sessionReset $sessionSeconds ([bool]$Seat.fiveHourWhole)
    $samples = @(Get-PantheonSamples $Seat)
    $limitSamples = if (-not $narrow) { $samples }
    if ($isClaude) {
        $allObj = $Seat.weeklyAll
        $allWin = if ($null -ne $allObj -and $null -ne $allObj.used) {
            New-PantheonWindow $allObj.used $allObj.reset 604800 ([bool]$allObj.whole)
        } elseif ($null -ne $weekly -and -not $isFableHero) { $weekly } else { $null }
        $allHist = if ($null -ne $Seat.historyAll) { $Seat.historyAll } else { $Seat.history }
        $allReset = if ($null -ne $allObj) { $allObj.reset } else { $Seat.reset }
        $allSamples = if (-not $narrow) { @(Get-PantheonSamples $Seat $allHist $allReset) } else { @() }
        if ($null -ne $allWin) { Add-LimitRow 'Week · all models' $allWin $T $true $allSamples $false }
        else { Add-PantheonUnavailableLimitRow 'Week · all models' 'No reading yet' $T }

        $fableObj = $Seat.weeklyFable
        if ($null -ne $fableObj -and $null -ne $fableObj.used) {
            $fableWin = New-PantheonWindow $fableObj.used $fableObj.reset 604800 ([bool]$fableObj.whole)
            $fableHist = if ($null -ne $Seat.historyFable) { $Seat.historyFable } else { @() }
            $fableSamples = if (-not $narrow) { @(Get-PantheonSamples $Seat $fableHist $fableObj.reset) } else { @() }
            Add-LimitRow 'Week · Fable' $fableWin $T $false $fableSamples $false
        } else {
            Add-PantheonUnavailableLimitRow 'Week · Fable' 'Not reported by provider' $T
        }
    } else {
        Add-LimitRow 'Weekly limit' $weekly $T $true $limitSamples $false
    }
    if ($session) {
        $sessionTitle = Get-PantheonSessionLabel $Seat
        if ($sessionTitle -ne 'Session') { $sessionTitle += ' session' }
        Add-LimitRow $sessionTitle $session $T $false @() $false
    }
    foreach ($model in $Seat.scoped) {
        if ($isClaude -and $model -and ($model.name -ieq 'Fable' -or [string]$model.id -imatch '(^|:)seven_day_fable$')) { continue }
        if ($null -ne $model -and $null -ne (Get-Left $model)) { Add-LimitRow $model.name $model $T $false @() $false }
    }
    $ui.LimitsHeader.Visibility = 'Visible'
    $ui.LimitsNote.Text = ''
    if ($null -eq $weekly -or -not $Fresh) { return }
    $pace = Get-PaceInfo $weekly $samples $Now
    $summary = Get-PaceSummary $pace $Now
    $risk = Test-PantheonPaceRisk $summary
    if ($summary -and $narrow) {
        $verdict = 'Chart · ' + (Format-PantheonPaceBasis $pace) + ' · ' + $summary.status
        $vb = New-TextBlock $verdict 14.5 (Get-PantheonPaceBrush $summary $T) 'SemiBold'
        $vb.Margin = '0,3,0,2'
        [void]$ui.HeroLines.Children.Add($vb)
    } elseif ($summary) {
        # The same amber cue as the overview for projected exhaustion. Reserve red text for a reached limit.
        $palette = if ($risk) { $T.pace.amber } elseif ($pace.limited) { $T.pace.gray } else { $T.pace[$summary.level] }
        Set-BoxColors $ui.PaceBox $palette $ui.PaceLabel $ui.PaceText $ui.PaceStatus
        if ($risk -or $pace.limited) { $ui.PaceStatus.Foreground = Get-PantheonPaceBrush $summary $T }
        $ui.PaceLabel.Text = 'Chart · ' + (Format-PantheonPaceBasis $pace)
        $ui.PaceStatus.Text = $summary.status; $ui.PaceText.Text = $summary.text
        $ui.PaceBarHost.Visibility = 'Collapsed'
        [Windows.Controls.Grid]::SetColumnSpan($ui.PaceBox, 3); $ui.PaceBox.Visibility = 'Visible'
        if ($script:CardLayout.columns -eq 2) {
            $budget = Get-DailyBudget $weekly $samples $Now
            $view = Get-PaceView $pace (Get-PaceInfo $session @() $Now) $Now $budget
            foreach ($line in $view.lines) {
                $text = New-TextBlock $line 15 $T.dimB
                $text.Margin = if ($ui.PaceLines.Children.Count) { '0,20,0,0' } else { '0,4,0,0' }
                [void]$ui.PaceLines.Children.Add($text)
            }
            $ui.PaceDetails.Visibility = 'Visible'
        }
    }
    $script:ChartInput = @{ window = $weekly; samples = $samples; pace = $pace; now = $Now; theme = $T; brush = $T[$ring + 'RingB']; level = $ring }
    # Measure top-down with ChartPanel collapsed so dark (first pass) and light (second pass) get identical heights.
    $ui.ChartPanel.Visibility = 'Collapsed'
    Measure-PantheonDetailTree $innerWidth $innerHeight $scale
    $chromeActual = 0.0
    foreach ($ch in $ui.Card.Child.Children) {
        if ([Windows.Controls.Grid]::GetRow($ch) -ne 2) { $chromeActual += $ch.DesiredSize.Height }
    }
    if ($chromeActual -le 0) { $chromeActual = if ($narrow) { 98.0 } else { 124.0 } }
    $availH = [Math]::Min($innerHeight, $ui.Card.Child.MaxHeight) - $chromeActual
    if ($narrow) {
        $leftH = $ui.LeftCol.DesiredSize.Height
        # Fit the full chart and weekday labels above the fold on 360 px (#572).
        $script:ChartH = [Math]::Max(96, [Math]::Min(166, [Math]::Floor($availH - $leftH - 126)))
    } elseif ($script:CardLayout.columns -eq 2) {
        # Trim trailing Pace breakdown rows so desktop detail fits with zero sliced text and zero scrollbar (keeping >=2 rows for TC-280).
        while ($ui.PaceLines.Children.Count -gt 2 -and $ui.LeftCol.DesiredSize.Height -gt ($availH - 10)) {
            $ui.PaceLines.Children.RemoveAt($ui.PaceLines.Children.Count - 1)
            Measure-PantheonDetailTree $innerWidth $innerHeight $scale
        }
        $limitsH = $ui.LimitsHeader.DesiredSize.Height + $ui.Rows.DesiredSize.Height
        # Fill the right column cleanly while leaving >=26 DIP below ChartDays so weekday labels stay visible without scrolling.
        $plotHeight = [Math]::Floor($availH - $limitsH - 146)
        $script:ChartH = [Math]::Max($script:CardLayout.chart_min_height, [Math]::Min(540, $plotHeight))
    } else { $script:ChartH = $script:CardLayout.chart_height }
    $ui.Chart.Height = $script:ChartH
    Update-Chart (Get-ChartGeometry $weekly $samples $pace $Now ($script:ChartW - 2) $script:ChartH) $T $T[$ring + 'RingB'] $ring
    Reset-PantheonMeasure
}

function Get-PantheonBottomFade {
    # Soft bottom fade on the narrow seat list so a scrollable row dissolves cleanly into the footer divider (#494).
    if ($null -eq $script:PantheonBottomFade) {
        $mask = New-Object Windows.Media.LinearGradientBrush
        $mask.StartPoint = New-Object Windows.Point(0, 0)
        $mask.EndPoint = New-Object Windows.Point(0, 1)
        [void]$mask.GradientStops.Add((New-Object Windows.Media.GradientStop([Windows.Media.Colors]::Black, 0.0)))
        [void]$mask.GradientStops.Add((New-Object Windows.Media.GradientStop([Windows.Media.Colors]::Black, 0.955)))
        [void]$mask.GradientStops.Add((New-Object Windows.Media.GradientStop([Windows.Media.Colors]::Transparent, 1.0)))
        $mask.Freeze()
        $script:PantheonBottomFade = $mask
    }
    return $script:PantheonBottomFade
}

function Update-PantheonView {
    param($Data, $T, $State, $Now)
    $ui = $script:UI
    $nowUnix = ConvertTo-Unix $Now
    # A timer redraws the card between polls. Expire a window even if the next poll fails.
    $rows = @(foreach ($seat in $Data.seats) {
        if (-not $seat) { continue }
        $weekEnded = $null -ne $seat.reset -and $seat.reset -le $nowUnix
        $hideSession = $weekEnded -or $script:CollectorFailure -or -not (Test-PantheonFresh $seat $nowUnix) -or
            ($null -ne $seat.sessionReset -and $seat.sessionReset -le $nowUnix)
        if (($weekEnded -and $null -ne $seat.weekly) -or ($hideSession -and $null -ne $seat.fiveHour)) {
            # Keep the collector snapshot intact for history and alert processing.
            $seat = if ($seat -is [hashtable]) { $seat.Clone() } else { $seat.PSObject.Copy() }
            if ($weekEnded) { $seat.weekly = $null }
            if ($hideSession) { $seat.fiveHour = $null }
        }
        $seat
    })
    $fresh = @($rows | Where-Object { -not $script:CollectorFailure -and (Test-PantheonFresh $_ $nowUnix) })
    $freshIds = @{}; $seatIds = @{}
    foreach ($seat in $rows) { $seatIds[$seat.seatId] = $true }
    foreach ($seat in $fresh) { $freshIds[$seat.id] = $true }
    $highest = $fresh | Sort-Object weekly -Descending | Select-Object -First 1
    $needsToken = $Data.status -eq 'no_token'
    $script:PantheonScoresStatus = [string]$Data.scoresStatus
    Set-PantheonPillState $State $rows $T $Data $Now

    if (-not $ui.PantheonHeader) {
        # The family title and footer stay visible while the middle row scrolls inside the work area.
        $base = $ui.Card.Child
        $title = $base.Children[0]
        $base.Children.Clear()
        $grid = New-Object Windows.Controls.Grid
        foreach ($height in 'Auto','Auto','*','Auto','Auto') {
            $row = New-Object Windows.Controls.RowDefinition
            $row.Height = $height
            [void]$grid.RowDefinitions.Add($row)
        }
        $grid.MaxWidth = 1600
        $ui.Card.Child = $grid
        $ui.PantheonHeader = New-Object Windows.Controls.StackPanel
        $ui.PantheonHeader.Margin = '0,12,0,12'
        $ui.PantheonScroll = New-Object Windows.Controls.ScrollViewer
        $ui.PantheonDetailScroll = New-Object Windows.Controls.ScrollViewer
        foreach ($viewer in $ui.PantheonScroll, $ui.PantheonDetailScroll) {
            $viewer.VerticalScrollBarVisibility = 'Auto'
            $viewer.HorizontalScrollBarVisibility = 'Disabled'
            [Windows.Controls.Grid]::SetRow($viewer, 2); [void]$grid.Children.Add($viewer)
        }
        $ui.PantheonScroll.add_ScrollChanged({
            param($sender)
            if ($sender.Tag -ne 'narrow') { $sender.OpacityMask = $null; return }
            $sender.OpacityMask = if ($sender.ScrollableHeight -gt 1 -and ($sender.ScrollableHeight - $sender.VerticalOffset) -gt 1) { Get-PantheonBottomFade } else { $null }
        })
        $ui.PantheonDetailScroll.Content = $ui.Columns
        [void]$grid.Children.Add($title)
        [Windows.Controls.Grid]::SetRow($ui.PantheonHeader, 1); [void]$grid.Children.Add($ui.PantheonHeader)
        [Windows.Controls.Grid]::SetRow($ui.Divider, 3); [void]$grid.Children.Add($ui.Divider)
        [Windows.Controls.Grid]::SetRow($ui.FooterText, 4); [void]$grid.Children.Add($ui.FooterText)
    }
    # The HW widget's frame: a dark gradient card with a 1 DIP neutral hairline, a gradient logo dot and a bold title.
    $frame = Get-PantheonFrame $T.name
    $isNarrowCard = $script:CardLayout.width -lt 760
    $ui.Card.Background = $frame.card; $ui.Card.BorderBrush = $frame.rim; $ui.Card.BorderThickness = '1.5'
    $ui.Card.CornerRadius = '16'; $ui.Card.Padding = if ($isNarrowCard) { '16,14,16,12' } else { '20' }
    $ui.CardMark.Background = $frame.mark; $ui.CardMark.Width = 14; $ui.CardMark.Height = 14; $ui.CardMark.CornerRadius = '7'
    # The logo dot's centre sits on the rows' dot column and the title starts where the account names start.
    $ui.CardMark.Margin = '2,2,10,0'
    $ui.CardTitle.FontWeight = 'Bold'
    # The seat chip ends where the rows' rules end, its text in the brighter muted tone.
    $ui.PlanBadge.Margin = '0'; $ui.PlanText.Foreground = $frame.sub
    $ui.Divider.Background = $frame.rule; $ui.Divider.Margin = '0,14,0,0'; $ui.Divider.Visibility = 'Visible'
    $ui.FooterText.FontSize = 15; $ui.FooterText.Foreground = $frame.sub; $ui.FooterText.Margin = '0,9,0,0'
    $header = $ui.PantheonHeader
    $header.Margin = '0,12,0,12'
    $ui.FooterText.ToolTip = $null
    Set-PantheonScrollTheme $ui.PantheonScroll $T
    Set-PantheonScrollTheme $ui.PantheonDetailScroll $T
    $header.Children.Clear()
    foreach ($key in 'Columns','PaceDetails','PaceBox','SessionPaceBox','StatusBar','ChartPanel','LimitsHeader','HeroVerdict','PlanBadge') { $ui[$key].Visibility = 'Collapsed' }
    $script:ChartInput = $null
    $ui.PantheonScroll.Visibility = 'Collapsed'
    $ui.PantheonDetailScroll.Visibility = 'Collapsed'
    $ui.CardTitle.Text = 'Pantheon'
    $ui.FooterText.Text = if ($script:Refreshing) { 'Refreshing Olympus readings…' } else { 'Readings from Olympus' }
    $selected = $rows | Where-Object { $_.id -eq $script:PantheonSelected } | Select-Object -First 1
    if ($selected -and -not $script:Refreshing) {
        $selectedApprox = ($selected.weeklyWhole -and (Test-QuotaPercentDecimal $selected.weekly)) -or
            ($selected.fiveHourWhole -and (Test-QuotaPercentDecimal $selected.fiveHour)) -or
            (@($selected.scoped | Where-Object { $_ -and $_.whole_percent -and (Test-QuotaPercentDecimal $_.used) }).Count -gt 0)
        if ($selectedApprox) {
            $ui.FooterText.Text = 'Readings from Olympus · ' + [char]0x2248 + ' source reports whole percent'
        }
    }
    # Both overview and seat detail fill the card's width so title, columns, and footer share 1 left and right edge (#576, #572).
    $ui.Card.Child.MaxWidth = if ($needsToken) { 1600 } else { [double]::PositiveInfinity }
    # Overview scales with card height; large-screen detail (2560+) scales proportionally so text stays crisp without empty side margins.
    $overview = -not $selected -and -not $needsToken -and $script:CardLayout.width -ge 760
    $detailScale = if ($selected -and $script:CardLayout.width -ge 1800 -and $script:CardLayout.height -ge 1000) {
        [Math]::Min(1.45, [Math]::Max(1.0, ($script:CardLayout.height - 32) / 860.0))
    } else { 1.0 }
    Set-PantheonScale $(if ($overview) { Get-PantheonScale $script:CardLayout.height $rows.Count } elseif ($selected) { $detailScale } else { 1.0 })
    $ui.Card.Width = if ($needsToken) { [Math]::Min(530, $script:CardLayout.width) } else { $script:CardLayout.width }
    $ui.Card.Height = if ($needsToken) { [double]::NaN } else { $script:CardLayout.height }
    if ($selected) {
        $back = New-PantheonAction (New-TextBlock '‹  All seats' 15 $T.accentTextB 'SemiBold') $T
        $back.Padding = '8,5'; $back.HorizontalAlignment = 'Left'
        $back.add_Click({ $script:PantheonSelected = $null; Update-View })
        [void]$header.Children.Add($back)
        Show-PantheonDetail $selected $T ($freshIds.ContainsKey($selected.id)) $Now
        return
    }
    $script:PantheonSelected = $null
    if ($needsToken) {
        Add-PantheonSetup $header $T $script:CardLayout
        return
    }

    $narrow = $script:CardLayout.width -lt 760
    if ($seatIds.Count -gt 0) {
        $ui.PlanBadge.Visibility = 'Visible'
        $ui.PlanText.Text = "$($seatIds.Count) seat" + $(if ($seatIds.Count -ne 1) { 's' } else { '' })
        if ($rows.Count -gt $seatIds.Count) { $ui.PlanText.Text += " · $($rows.Count) limits" }
    }
    # The rows lead (highest weekly usage first); the header only says when there is nothing current to show.
    if (-not $highest) {
        $state = if ($null -eq $Data -and -not $script:CollectorFailure) { 'Reading seats…' } else { 'No current readings' }
        [void]$header.Children.Add((New-TextBlock $state 16 $T.fgB 'Bold'))
    }
    if ($script:CollectorFailure -or $Data.message) {
        $problem = New-TextBlock $(if ($script:CollectorFailure) { $script:CollectorFailure } else { $Data.message }) 15 $frame.amber
        if (-not $script:CollectorFailure -and $Data.status -eq 'unauthorized') {
            # A refused token is fixed here, like the score token below, not only from the pill's menu.
            $note = New-Object Windows.Controls.WrapPanel
            $problem.VerticalAlignment = 'Center'; $problem.Margin = '0,0,10,0'
            [void]$note.Children.Add($problem)
            $action = New-PantheonAction (New-TextBlock 'Add Olympus token' 15 $frame.fg 'SemiBold') $T
            $action.Padding = '10,4'; $action.BorderThickness = '1'; $action.Background = $T.headerTintB
            $action.add_Click({ Show-PantheonTokenDialog })
            [void]$note.Children.Add($action)
            [void]$header.Children.Add($note)
        } else { [void]$header.Children.Add($problem) }
    }
    if ($Data.scoresMessage -and $Data.scoresStatus -ne 'ok') {
        $note = New-Object Windows.Controls.WrapPanel
        $note.Margin = '0,6,0,0'
        $text = New-TextBlock $Data.scoresMessage 15 $T.dimB
        $text.VerticalAlignment = 'Center'; $text.Margin = '0,0,10,0'
        [void]$note.Children.Add($text)
        if ($Data.scoresStatus -in 'no_token','unauthorized') {
            $action = New-PantheonAction (New-TextBlock 'Add score token' 15 $frame.fg 'SemiBold') $T
            $action.Padding = '10,4'; $action.BorderThickness = '1'; $action.Background = $T.headerTintB
            $action.add_Click({ Show-PantheonTokenDialog -Kind scores })
            [void]$note.Children.Add($action)
        }
        [void]$header.Children.Add($note)
    }
    if ($Data.registryMessage -and $Data.registryStatus -ne 'ok' -and $Data.message -ne $Data.registryMessage) {
        $regNote = New-TextBlock ([string]$Data.registryMessage) 15 $frame.amber
        $regNote.Margin = '0,6,0,0'
        [void]$header.Children.Add($regNote)
    }
    if ($narrow -and $header.Children.Count -eq 0) { $header.Margin = '0,6,0,0' }
    if ($rows.Count -eq 0) { return }
    $ui.PantheonScroll.Visibility = 'Visible'
    # A grid, not a stack: its star rows stretch to the viewport, so no empty band sits above the footer.
    $list = New-Object Windows.Controls.Grid
    foreach ($height in 'Auto', 'Auto') {
        $slot = New-Object Windows.Controls.RowDefinition; $slot.Height = $height; [void]$list.RowDefinitions.Add($slot)
    }
    $ui.PantheonScroll.Content = $list
    if (-not $narrow) {
        $columns = New-PantheonGrid
        $columns.Margin = '4,0,8,8'
        $names = @($script:PantheonColumnNames)
        if (@($rows | Where-Object { $_.sessionSeconds -and $_.sessionSeconds -ne 18000 }).Count) {
            $names[[array]::IndexOf($names, '5-HOUR')] = 'SESSION'
        }
        for ($i=0; $i -lt $names.Count; $i++) {
            $label = New-TextBlock $names[$i] 12 $frame.sub 'SemiBold'
            if ($i -eq 0) { $label.Margin = '22,0,0,0' } else { $label.HorizontalAlignment = 'Center' }
            Add-PantheonCell $columns $label $i
        }
        [void]$list.Children.Add($columns)
    }
    $line = New-Object Windows.Controls.Border
    $line.Height = 1; $line.Background = $frame.rule
    [Windows.Controls.Grid]::SetRow($line, 1); [void]$list.Children.Add($line)
    $hues = Get-PantheonHueMap $rows
    # Rows are at least 52 DIP and share the list's height up to 92 DIP each, so wrapped sub-lines fit without scrolling.
    $rowHeight = 52
    # A row may expire between collector polls. Fresh rows always precede unknowns.
    $ordered = @($fresh) + @($rows | Where-Object { -not $freshIds.ContainsKey($_.id) })
    foreach ($seat in $ordered) {
        $hue = $frame.hues[$hues[[string]$seat.seatId]]
        Add-PantheonRow $list $seat $T ($freshIds.ContainsKey($seat.id)) $narrow $Now $rowHeight $hue
    }
    if (-not $narrow) {
        # Start with the height-based scale, then use the measured column widths to fit the card.
        $inner = $script:CardLayout.width - 42
        $zoom = if ($script:CardLayout.zoom) { [double]$script:CardLayout.zoom } else { 1.0 }
        $measured = Measure-PantheonColumns $list
        $scale = $script:PantheonScale
        while ($true) {
            $natural = Get-PantheonColumns $measured.identity $measured.numbers ($scale * $zoom) ([double]::PositiveInfinity) $measured.headers
            if ($scale -le 1.0 -or ($natural.width + 12) * $scale -le $inner) { break }
            $scale = [Math]::Max(1.0, $scale - 0.02)
        }
        if ($scale -ne $script:PantheonScale) { Set-PantheonScale $scale }
        if ($natural.width + 12 -gt $inner) {
            # Even at normal type size the columns need more room. Use the phone rows here too.
            $narrow = $true
            $list.Children.Clear()
            $list.RowDefinitions.RemoveRange(2, $ordered.Count)
            [void]$list.Children.Add($line)
            foreach ($seat in $ordered) {
                $hue = $frame.hues[$hues[[string]$seat.seatId]]
                Add-PantheonRow $list $seat $T ($freshIds.ContainsKey($seat.id)) $true $Now $rowHeight $hue
            }
        } else {
            [void](Set-PantheonColumns $measured ($scale * $zoom) ($inner / $scale - 12))
        }
    }
    # Wide rows stretch to the footer and draw their own bottom rule; narrow scrollable lists keep the footer divider
    # and softly fade the bottom edge into it (#494).
    $ui.PantheonScroll.Tag = if ($narrow) { 'narrow' } else { 'wide' }
    $ui.PantheonScroll.OpacityMask = if ($narrow) { Get-PantheonBottomFade } else { $null }
    $ui.Divider.Visibility = if ($narrow) { 'Visible' } else { 'Collapsed' }
    $ui.FooterText.Margin = '4,10,0,4'
    $hasWhole = @($rows | Where-Object {
        ($_.weeklyWhole -and ((Test-QuotaPercentDecimal $_.weekly) -or
            ($freshIds.ContainsKey($_.id) -and ((Test-QuotaPercentDecimal $_.last6h ([double]::PositiveInfinity)) -or (Test-QuotaPercentDecimal $_.last24h ([double]::PositiveInfinity)))))) -or
        ($_.fiveHourWhole -and (Test-QuotaPercentDecimal $_.fiveHour))
    }).Count -gt 0
    $resetLegend = 'Reset credits: redeemable weekly resets (' + [char]0x2013 + ' none, ? unreadable)'
    $ui.FooterText.Text = if ($hasWhole) {
        'Readings from Olympus · ' + $resetLegend + ' · ' + [char]0x2248 + ' whole percent'
    } else {
        'Readings from Olympus · ' + $resetLegend
    }
    if ($narrow) {
        $ui.FooterText.ToolTip = $ui.FooterText.Text
        $ui.FooterText.Text = 'Readings from Olympus'
        $ui.FooterText.Margin = '4,6,0,2'
        if ($hasWhole) { $ui.FooterText.Text += '  ·  ' + [char]0x2248 + ' whole percent' }
    }
}

# Draw the same controls as the visible widget. Width and height are the primary work area in DIP.
function Export-PantheonSnapshot {
    param([string]$Folder, [double]$Width, [double]$Height)
    $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Folder)
    [void][IO.Directory]::CreateDirectory($path)
    $card = New-FromXaml $script:CardXaml
    Initialize-CardControls $card
    Set-CardLayout (Get-CardLayout $Width $Height $Width $Height)
    $pill = New-PillVisual
    $script:Pills = @($pill)
    $script:PantheonSelected = $null
    Update-View

    $scale = [Windows.Media.VisualTreeHelper]::GetDpi($card).DpiScaleX
    $pillRoot = $pill.Win.Content
    $pill.Win.Content = $null
    Save-RenderPng $pillRoot (Join-Path $path 'pill.png') $scale

    $body = $card.Content
    $card.Content = $null
    $body.Margin = '0'
    $body.Effect = $null
    $frame = New-Object Windows.Controls.Border
    $frame.Width = $Width; $frame.Height = $Height
    $body.HorizontalAlignment = 'Center'; $body.VerticalAlignment = 'Center'
    $frame.Child = $body
    [Windows.Documents.TextElement]::SetFontFamily($frame, $card.FontFamily)
    [Windows.Media.TextOptions]::SetTextFormattingMode($frame, [Windows.Media.TextFormattingMode]::Display)
    Save-RenderPng $frame (Join-Path $path 'overview.png') $scale
}

function New-PantheonRenderData {
    # Synthetic seats and readings for the offline family renderer.
    param([string]$Kind, [DateTime]$Now)
    $script:PantheonSelected = $null
    if ($Kind -eq 'loading') { return $null }
    if ($Kind -eq 'signin') { return @{schema_version=1; status='no_token'; seats=@()} }
    $nowUnix = [long](ConvertTo-Unix $Now)
    $fixture = @(
        @('Atlas', 'Studio', 99.72, 38.40, 'Too fast', 9.42, 31.25, $false),
        @('Orion', 'Workstation', 78.35, 12.60, 'Cutting close', 4.15, 18.62, $false),
        @('Selene', 'Notebook', 58.14, 9.20, 'On pace', 2.34, 12.48, $false),
        @('Nova', 'Studio', 49.00, 0.00, 'On pace', 0.00, 7.54, $false),
        @('Vega', 'Lab', 36.82, 8.15, 'On pace', 1.85, 6.24, $false),
        @('Lyra', 'Notebook', 22.45, 0.00, 'On pace', 0.00, 3.92, $false),
        @('Polaris', 'Workstation', 6.00, 0.00, 'On pace', 0.00, 1.00, $true),
        @('Hyperion · Gemini', 'Studio, Lab', 39.25, $null, $null, 3.24, 11.08, $false),
        @('Hyperion · Claude and GPT', 'Studio, Lab', 30.64, $null, $null, 1.52, 8.73, $false),
        # A seat Olympus has read for under a day (whole-percent source): last 6 hours known, last 24 not yet.
        @('Kronos', 'Studio, Workstation, Lab', 34.00, $null, $null, 3.00, $null, $true))
    # Each seat's shares for output, pace, active, quality, efficiency and readiness; $null means no data.
    $shareSets = @(@(0.95,0.9,1,0.9,1,1), @(0.8,0.6,0.9,0.7,0.8,1), @(0.7,0.5,0.8,0.6,0.7,1),
        @(0.3,0.4,0.6,0.5,0.6,1), @(0.9,0.85,0.8,0.8,0.7,1), @(0.4,$null,0.5,$null,0.6,0), @(0.6,0.5,0.7,$null,0.5,1), @(0.7,0.8,0.75,0.6,0.8,1))
    $partInfo = @(@('output','Output',30,'4 merged PRs today'), @('pace','Pace',25,'12 weekly points used, 9 planned so far'),
        @('active','Active hours',15,'6 of 8 working hours active'), @('quality','Quality',15,'1 of 5 runs needed a retry'),
        @('efficiency','Efficiency',10,'Most tokens went to finished work'), @('readiness','Readiness',5,'Seat ready for work'))
    $scores = @{}
    for ($s = 0; $s -lt $shareSets.Count; $s++) {
        $observed = 0.0
        for ($p = 0; $p -lt 6; $p++) { if ($null -ne $shareSets[$s][$p]) { $observed += $partInfo[$p][2] } }
        $total = 0.0; $worst = $null; $worstLost = 0.0
        $parts = @(for ($p = 0; $p -lt 6; $p++) {
            $share = $shareSets[$s][$p]
            $lost = $null
            if ($null -ne $share) {
                $lost = 100.0 * $partInfo[$p][2] / $observed * (1 - $share); $total += 100.0 * $partInfo[$p][2] / $observed * $share
                if ($lost -gt $worstLost) { $worstLost = $lost; $worst = $p }
            }
            [pscustomobject]@{key=$partInfo[$p][0]; label=$partInfo[$p][1]; weight=$partInfo[$p][2]; lost=$lost
                why=$(if ($null -eq $share) { 'No reading today' } else { $partInfo[$p][3] })}
        })
        $value = [int][Math]::Round($total)
        $band = if ($value -ge 80) { 'green' } elseif ($value -ge 50) { 'amber' } else { 'red' }
        $id = if ($s -eq 7) { 'pool-seat' } else { "seat-$s" }
        $scores[$id] = [pscustomobject]@{id=$id; score=$value; band=$band; weakest=$parts[$worst].key
            weakestWhy=$parts[$worst].why; computedAt=''; parts=$parts}
    }
    $shortRates = @(3.8, 2.0, 2.5, 0.0, 0.4, $null, 0.2, 2.0, 0.4, 2.6)
    $rows = @(for ($i = 0; $i -lt $fixture.Count; $i++) {
        $name,$machine,$weekly,$session,$pace,$last6h,$last24h,$whole = $fixture[$i]
        $isPool = $name.StartsWith('Hyperion · ')
        if ($Kind -eq 'pools' -and $isPool) {
            $weekly,$session = if ($i -eq 7) { 93.42, 48.15 } else { 91.28, 0.00 }
        } elseif ($Kind -eq 'stale') {
            $weekly = $null; $session = $null; $last6h = $null; $last24h = $null
        }
        $noOldReading = 'Readings for this limit start less than 24 h ago, so the use over 24 h is unknown.'
        $reset = $nowUnix + 136800 + $i * 7600
        $read = if ($null -eq $weekly) { $nowUnix - 4500 } else { $nowUnix - 65 * ($i + 1) }
        $points = @(if ($null -ne $weekly) {
            for ($h=0; $h -le 18; $h++) {
                $progress = $h / 18.0
                @{t = [long](($reset-604800) + ($read - ($reset-604800)) * $progress); p = [Math]::Round($weekly * [Math]::Pow($progress, 1.35), 2)}
            }
        })
        $seatId = if ($isPool) { 'pool-seat' } else { "seat-$i" }
        $tool = if ($i -le 5) { 'claude' } elseif ($i -eq 6) { 'codex' } elseif ($isPool) { 'antigravity' } else { 'grok' }
        $activeLimit = 'all'
        $weeklyAllObj = $null
        $weeklyFableObj = $null
        $historyAll = $points
        $historyFable = @()
        if ($tool -eq 'claude' -and $null -ne $weekly) {
            if ($i -eq 4) {
                # Vega: Fable (36.82%) is more used than all models (18.40%) -> normal view shows Fable with tag.
                $activeLimit = 'fable'
                $allUsed = 18.40
                $allReset = $reset + 14400
                $weeklyAllObj = [pscustomobject]@{ used=$allUsed; whole=$false; reset=$allReset; pace2h=0.2; pace2hPartial=$false; pace24h=0.15; last6h=0.9; last24h=3.1; last6hNote=''; last24hNote='' }
                $weeklyFableObj = [pscustomobject]@{ used=$weekly; whole=[bool]$whole; reset=$reset; pace2h=$shortRates[$i]; pace2hPartial=$false; pace24h=$(if ($null -ne $last24h) { $last24h / 24.0 }); last6h=$last6h; last24h=$last24h; last6hNote=''; last24hNote='' }
                $historyAll = @(for ($h=0; $h -le 18; $h++) { $pr = $h / 18.0; @{ t=[long](($allReset-604800) + ($read - ($allReset-604800)) * $pr); p=[Math]::Round($allUsed * [Math]::Pow($pr, 1.35), 2) } })
                $historyFable = $points
            } elseif ($i -eq 5) {
                # Lyra: Fable not reported by provider -> normal view shows all models, extended shows Not available.
                $weeklyAllObj = [pscustomobject]@{ used=$weekly; whole=[bool]$whole; reset=$reset; pace2h=$shortRates[$i]; pace2hPartial=$false; pace24h=$(if ($null -ne $last24h) { $last24h / 24.0 }); last6h=$last6h; last24h=$last24h; last6hNote=''; last24hNote='' }
                $weeklyFableObj = $null
            } else {
                # All models more used than Fable (Atlas selected in details shows both Week · all models & Week · Fable).
                $fableUsed = if ($i -eq 0) { 36.45 } else { [Math]::Round([Math]::Max(2.0, $weekly * 0.35), 2) }
                $fableReset = $reset + 7200
                $weeklyAllObj = [pscustomobject]@{ used=$weekly; whole=[bool]$whole; reset=$reset; pace2h=$shortRates[$i]; pace2hPartial=($i -eq 2); pace24h=$(if ($null -ne $last24h) { $last24h / 24.0 }); last6h=$last6h; last24h=$last24h; last6hNote=''; last24hNote='' }
                $weeklyFableObj = [pscustomobject]@{ used=$fableUsed; whole=$false; reset=$fableReset; pace2h=0.4; pace2hPartial=$false; pace24h=0.3; last6h=1.5; last24h=7.2; last6hNote=''; last24hNote='' }
                $historyFable = @(for ($h=0; $h -le 18; $h++) { $pr = $h / 18.0; @{ t=[long](($fableReset-604800) + ($read - ($fableReset-604800)) * $pr); p=[Math]::Round($fableUsed * [Math]::Pow($pr, 1.35), 2) } })
            }
        }
        $rr = if ($i -eq 6) {
            [pscustomobject]@{ status='available'; count=1; expiresAt=($nowUnix + 12 * 86400); source='Codex wham/rate-limit-reset-credits' }
        } elseif ($i -eq 5) {
            [pscustomobject]@{ status='unreadable'; count=$null; expiresAt=$null; source='macOS ClaudeUsageWidget does not query cedar_ember' }
        } elseif ($isPool) {
            [pscustomobject]@{ status='unsupported'; count=0; expiresAt=$null; source='Google Antigravity has no redeemable weekly resets' }
        } elseif ($i -eq 9) {
            [pscustomobject]@{ status='unsupported'; count=0; expiresAt=$null; source='xAI Grok has no redeemable weekly resets' }
        } else {
            [pscustomobject]@{ status='available'; count=0; expiresAt=$null; source='Claude api/oauth/usage (cedar_ember)' }
        }
        [pscustomobject]@{id="row-$i"; seatId=$seatId; tool=$tool; score=$scores[$seatId]
            weeklySeconds=604800; sessionSeconds=$(if ($null -ne $session) { 18000 })
            subscription=$(if ($i -eq 9) { [pscustomobject]@{plan='Example plan'; extraUsedCents=$null; extraCapCents=500; capSource='owner'; prepaidCents=250; sessionOffered=$false} })
            name=$name; machine=$machine; weekly=$weekly; weeklyWhole=[bool]$whole; fiveHour=$session; fiveHourWhole=[bool]$whole; stale=($null -eq $weekly)
            activeLimit=$activeLimit; weeklyAll=$weeklyAllObj; weeklyFable=$weeklyFableObj
            pace2h=$(if ($null -ne $weekly) { $shortRates[$i] }); pace2hPartial=($i -eq 2)
            pace24h=$(if ($null -ne $last24h) { $last24h / 24.0 })
            last6h=$last6h; last24h=$last24h
            last6hNote=$(if ($null -eq $last6h) { $noOldReading } else { '' }); last24hNote=$(if ($null -eq $last24h) { $noOldReading } else { '' })
            reset=$reset; sessionReset=($nowUnix + 7200); lastRead=$read; history=$points; historyAll=$historyAll; historyFable=$historyFable; pace=$pace; redeemableResets=$rr
            scoped=@()}
    })
    if ($Kind -eq 'details') { $script:PantheonSelected = 'row-0' }
    $rows = @($rows | Sort-Object weekly -Descending)
    return @{schema_version=1; status='ok'; seats=$rows; message=''; scoresStatus='ok'; scoresMessage=''}
}

function Set-PantheonScrollTheme {
    param($Viewer, $T)
    if (-not $script:PantheonScrollStyle) {
        $script:PantheonScrollStyle = New-FromXaml @'
<Style TargetType="ScrollBar" xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <Setter Property="Width" Value="9"/><Setter Property="MinWidth" Value="0"/>
  <Setter Property="Template"><Setter.Value>
    <ControlTemplate TargetType="ScrollBar">
      <Grid Background="Transparent" Margin="3,2,0,2">
        <Track x:Name="PART_Track" Orientation="Vertical" IsDirectionReversed="True">
          <Track.DecreaseRepeatButton><RepeatButton Command="ScrollBar.PageUpCommand" Focusable="False" Opacity="0"/></Track.DecreaseRepeatButton>
          <Track.Thumb><Thumb MinHeight="18"><Thumb.Template><ControlTemplate TargetType="Thumb"><Border Background="{DynamicResource PantheonThumb}" CornerRadius="3"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
          <Track.IncreaseRepeatButton><RepeatButton Command="ScrollBar.PageDownCommand" Focusable="False" Opacity="0"/></Track.IncreaseRepeatButton>
        </Track>
      </Grid>
    </ControlTemplate>
  </Setter.Value></Setter>
</Style>
'@
    }
    $Viewer.Resources[[Windows.Controls.Primitives.ScrollBar]] = $script:PantheonScrollStyle.PSObject.BaseObject
    $Viewer.Resources['PantheonThumb'] = $T.trackB.PSObject.BaseObject
}

function Add-PantheonSetup {
    param($Header, $T, $Layout)
    $panel = New-Object Windows.Controls.StackPanel
    $title = New-TextBlock 'Connect to Olympus' 26 $T.fgB 'SemiBold'
    [void]$panel.Children.Add($title)
    $body = New-TextBlock 'In AI tool access, create a read-only token with olympus.read access. Add it here to see your seats.' 16 $T.dimB
    $body.Margin = '0,8,0,18'; [void]$panel.Children.Add($body)
    $actions = New-Object Windows.Controls.WrapPanel
    foreach ($label in 'Open token page', 'Add Olympus token') {
        $isPrimary = ($label -eq 'Add Olympus token')
        $labelBrush = if ($isPrimary) { (Get-PantheonFrame $T.name).fg } else { $T.accentTextB }
        $action = New-PantheonAction (New-TextBlock $label 15 $labelBrush 'SemiBold') $T
        $action.Padding = '12,7'; $action.Margin = '0,0,8,5'; $action.BorderThickness = '1'
        if (-not $isPrimary) { $action.add_Click({ Start-Process $script:UsageUrl }) }
        else { $action.Background = $T.headerTintB; $action.add_Click({ Show-PantheonTokenDialog }) }
        [void]$actions.Children.Add($action)
    }
    [void]$panel.Children.Add($actions)
    $box = New-Object Windows.Controls.Border
    $box.Width = [Math]::Min(480, [Math]::Max(150, $Layout.width - 50))
    $box.Padding = if ($Layout.width -lt 550) { '16' } else { '24' }
    $box.CornerRadius = 12; $box.Background = $T.boxBgB; $box.BorderBrush = $T.lineB; $box.BorderThickness = '1'
    $box.VerticalAlignment = 'Center'; $box.HorizontalAlignment = 'Center'; $box.Child = $panel
    [void]$Header.Children.Add($box)
}

function Get-PantheonPillShare {
    # 1 weekly share on the pill: its text, level colour (the pace cue included), old-reading mark, whole-percent flag and spoken description.
    param($Reading, [string]$Name, $Now, $NowUnix)
    $used = $Reading.weekly
    $value = if ($null -eq $used) { [string][char]0x2014 } else { Format-UsedShare $used }
    $whole = [bool]($Reading.weeklyWhole -and (Test-QuotaPercentDecimal $used))
    $isFable = ($null -ne $Reading -and $null -ne $used -and [string]$Reading.activeLimit -eq 'fable')
    $tag = if ($isFable) { 'Fable' } else { '' }
    $level = Get-PantheonLevel $used
    $description = if ($null -eq $used) { "$Name weekly usage unknown" } elseif ($isFable) { "$Name · Fable $value weekly" } else { "$Name $value weekly" }
    if ($whole) { $description += ", $script:PantheonWholeTip" }
    # Pace risk: a seat whose pace word on the overview is amber ("Too fast", "Cutting close") shows its share at
    # least in amber, even while the ramp would still say green, so the pill warns before the limit; a share
    # already amber or orange keeps its colour, and red stays for 100% only.
    $pace = Get-PantheonPace $Reading $Now
    if (Test-PantheonPaceRisk $pace) {
        if ($level -eq 'green') { $level = 'amber' }
        $description += ", $($pace.status.ToLowerInvariant())"
    }
    $stale = $false
    if ($Reading -and ($script:CollectorFailure -or -not (Test-PantheonFresh $Reading $NowUnix))) {
        $age = if ($null -ne $Reading.lastRead) { Format-Age ([DateTimeOffset]::FromUnixTimeSeconds($Reading.lastRead)) $Now } else { 'unknown time' }
        $description += ", last read $age"
        $value += '*'
        $stale = $true
    }
    return @{ value = $value; tag = $tag; weekly = $used; whole = $whole; level = $level; stale = $stale; description = $description }
}

# An Antigravity seat's 2 quota pools, in the fixed order its pill cell shows them, each with the short tag that
# marks its share there (the full names are in the tooltip and on the overview).
$script:PantheonPools = @(@{ name = 'Gemini'; tag = 'G' }, @{ name = 'Claude and GPT'; tag = 'C' })

function Get-PantheonPillMetrics {
    param($Rows, $Now)
    $nowUnix = ConvertTo-Unix $Now
    $labels = @{}
    $hues = Get-PantheonHueMap $Rows
    # Each cell is labelled with the seat's full name as Olympus gives it, in HW's caps (owner request: full names,
    # never abbreviations). Labels are given in seat ID order, so a name the registry repeats is numbered the same way
    # as readings change.
    $metrics = foreach ($group in @($Rows | Group-Object { $_.seatId } | Sort-Object Name)) {
        $account = ($group.Group[0].name -replace ' · (Gemini|Claude and GPT)$', '').Trim()
        $prefix = ($account -replace '\s+', ' ').Trim().ToUpperInvariant()
        if (-not $prefix) { $prefix = ([string]$group.Name).ToUpperInvariant() }
        $label = $prefix; $suffix = 2
        while ($labels.ContainsKey($label)) { $label = "$prefix $suffix"; $suffix++ }
        $labels[$label] = $true
        $current = @($group.Group | Where-Object { $null -ne $_.weekly -and ($null -eq $_.reset -or $_.reset -gt $nowUnix) })
        $reading = $current | Sort-Object @{Expression={$_.weekly};Descending=$true}, @{Expression={$_.lastRead};Descending=$true} | Select-Object -First 1
        $share = Get-PantheonPillShare $reading $account $Now $nowUnix
        # An Antigravity seat has 2 quota pools, Gemini and Claude and GPT, each with its own weekly limit. Its 1 cell
        # keeps the seat's name over 2 side-by-side shares, each tagged with its pool ("G 45%", "C 88%") and with its
        # own colour, pace cue, old-reading mark and bar, so the pill shows both pools as the overview does. The seat
        # is placed by its higher pool.
        $pools = @()
        if (@($group.Group | Where-Object { [string]$_.name -match ' · (Gemini|Claude and GPT)$' }).Count) {
            $pools = @(foreach ($pool in $script:PantheonPools) {
                $row = @($group.Group | Where-Object { [string]$_.name -match " · $($pool.name)`$" } |
                    Sort-Object @{Expression={$_.lastRead};Descending=$true})[0]
                $poolReading = if ($null -ne $row.weekly -and ($null -eq $row.reset -or $row.reset -gt $nowUnix)) { $row }
                $part = Get-PantheonPillShare $poolReading "$account · $($pool.name)" $Now $nowUnix
                [pscustomobject]@{tag=$pool.tag; pool=$pool.name; value=$part.value; weekly=$part.weekly; whole=$part.whole; level=$part.level
                    stale=$part.stale; description=$part.description}
            })
            $share.value = ($pools | ForEach-Object { "$($_.tag) $($_.value)" }) -join ' '
            $share.stale = @($pools | Where-Object stale).Count -gt 0
            $share.whole = @($pools | Where-Object whole).Count -gt 0
            $share.description = ($pools.description -join ' · ')
        }
        [pscustomobject]@{name=$account; seatId=$group.Name; label=$label; hue=$hues[[string]$group.Name]; value=$share.value
            tag=$share.tag; weekly=$share.weekly; whole=$share.whole; level=$share.level; stale=$share.stale; description=$share.description; pools=$pools}
    }
    $metrics | Sort-Object @{Expression={$_.weekly};Descending=$true}, name, seatId
}

function Set-PantheonPillState {
    param($State, $Rows, $T, $Data, $Now)
    $State.metrics = @(Get-PantheonPillMetrics $Rows $Now)
    $State.theme = $T
    $State.message = if ($Data.status -in 'no_token','unauthorized') { 'Add token' }
        elseif ($null -eq $Data -and -not $script:CollectorFailure) { 'Loading…' } else { 'No readings' }
    $State.a11y = if ($State.metrics.Count) { 'Pantheon · ' + ($State.metrics.description -join ' · ') } else { 'Pantheon · ' + $State.message }
    $script:PillState = $State
    foreach ($pill in $script:Pills) { Update-PillVisual $pill }
}

# The pill's meter, HW's look (Painter.Bar in system-stats-widget): a full-width track with rounded ends (HW's #FFFFFF at
# 14% dark, #111827 at 18% light), filled from the left to the weekly share with a gradient within the number's level
# colour, never narrower than it is tall (a dot even at 0-2%). An old reading's fill is muted; no reading is the track
# alone. 2 star columns (share : 100 - share) size the fill, so it follows the cell's width without measuring.
$script:PantheonBarHeight = 2.6
# The pill cell's 3 lines (DIP), HW's sizes (Painter.Pill in system-stats-widget's Render.cs): an 8.6 bold label in a
# 9.4 line over a 13 bold share in a 15 line that starts 1.5 higher, over the 2.6 bar 0.4 below, inside the 31 DIP
# within the 34 DIP pill's rim, lifted 0.35 so the block starts 3.7 DIP from the pill's top, as on HW. WPF sets small
# caps about 1.4 DIP lower in their line than GDI+ does, so the label is drawn that much higher (a render shift, no
# layout change); then the caps, digits and bar land within 1 px of HW's at 100 % and 150 %. The text keeps 4 DIP from
# each side of the cell and the bar 8 DIP (HW's inset), so a 44 DIP cell (HW's) holds a short name and a longer name
# widens only its own cell.
$script:PantheonPillType = @{ label = 8.6; labelLine = 9.4; value = 13; valueLine = 15; valueGap = -1.5; barGap = 0.4; lift = 0.7
    labelRaise = 1.4; textPad = 5; barInset = 8; cell = 44; compactCell = 38; hairline = 15; poolGap = 2 }

function New-PantheonPillBar {
    param($Used, $Brush, [bool]$Stale, [bool]$Dark)
    $h = $script:PantheonBarHeight
    $bar = New-Object Windows.Controls.Grid
    $bar.Name = 'Bar'; $bar.Height = $h; $bar.HorizontalAlignment = 'Stretch'; $bar.SnapsToDevicePixels = $true
    $track = New-Object Windows.Controls.Border
    $track.Name = 'Track'; $track.CornerRadius = $h / 2
    $track.Background = Get-Brush $(if ($Dark) { '#24FFFFFF' } else { '#2E111827' })
    [Windows.Controls.Grid]::SetColumnSpan($track, 2)
    [void]$bar.Children.Add($track)
    $share = if ($null -ne $Used) { [Math]::Max(0.0, [Math]::Min(100.0, [double]$Used)) }
    foreach ($weight in @($(if ($null -ne $share) { $share } else { 0.0 }), $(if ($null -ne $share) { 100.0 - $share } else { 100.0 }))) {
        $col = New-Object Windows.Controls.ColumnDefinition
        $col.Width = New-Object Windows.GridLength($weight, 'Star')
        [void]$bar.ColumnDefinitions.Add($col)
    }
    if ($null -eq $share) { return $bar }
    $bar.ColumnDefinitions[0].MinWidth = $h
    $color = $Brush.Color
    $fill = New-Object Windows.Controls.Border
    $fill.Name = 'Fill'; $fill.CornerRadius = $h / 2
    if ($Stale) { $fill.Background = $Brush }
    else {
        # HW's fill runs from a softer tone to the full colour; here both ends stay in the level colour.
        $from = [Windows.Media.Color]::FromArgb(166, $color.R, $color.G, $color.B)
        $gradient = New-Object Windows.Media.LinearGradientBrush($from, $color, 0.0)
        $gradient.Freeze(); $fill.Background = $gradient
    }
    [void]$bar.Children.Add($fill)
    return $bar
}

function Update-PantheonPillVisual {
    param($Ui, $State)
    $theme = $State.theme
    $Ui.Pill.ToolTip = $State.a11y
    [Windows.Automation.AutomationProperties]::SetName($Ui.Pill, $State.a11y)
    $Ui.PillContent.Children.Clear()
    # The HW pill: a gradient capsule with a 1.5 DIP rainbow rim and hairlines between the cells.
    $frame = Get-PantheonFrame $theme.name
    $Ui.Pill.Background = $frame.pill; $Ui.Pill.BorderBrush = $frame.rim; $Ui.Pill.BorderThickness = '1.5'
    $Ui.Pill.CornerRadius = 17; $Ui.Pill.Padding = '8,0'
    $Ui.PillContent.HorizontalAlignment = 'Center'
    [Windows.Media.TextOptions]::SetTextFormattingMode($Ui.Pill, [Windows.Media.TextFormattingMode]::Display)
    if (-not $State.metrics.Count) {
        $message = New-TextBlock $State.a11y 13 $theme.pillFgB 'SemiBold'
        [void]$Ui.PillContent.Children.Add($message)
    }
    foreach ($metric in $State.metrics) {
        # Each cell, as on the HW pill: the seat's full name in bold caps in its own hue over the weekly share in its
        # level colour (amber too when its pace is too fast), which leads, over a 2.6 DIP bar filled to that share in
        # the same colour (owner request, #505). A 1 DIP hairline 15 DIP tall, inset from the rim, sits between cells;
        # even side padding keeps the name, the digits and the bar off the hairlines.
        $type = $script:PantheonPillType
        if ($Ui.PillContent.Children.Count) {
            $rule = New-Object Windows.Shapes.Rectangle
            $rule.Name = 'Hairline'; $rule.Width = 1; $rule.Height = $type.hairline; $rule.Fill = $frame.divider
            $rule.VerticalAlignment = 'Center'; $rule.SnapsToDevicePixels = $true; $rule.UseLayoutRounding = $true
            [void]$Ui.PillContent.Children.Add($rule)
        }
        $cell = New-Object Windows.Controls.Border
        $cell.Name = 'Cell'; $cell.Padding = New-Object Windows.Thickness($type.textPad, 0, $type.textPad, 0)
        $cell.MinWidth = if ($script:Settings.compact) { $type.compactCell } else { $type.cell }
        $cell.ToolTip = $metric.description
        $stack = New-Object Windows.Controls.StackPanel
        $hue = $frame.hues[$metric.hue]
        $label = New-TextBlock $metric.label $type.label $(if ($hue) { $hue.text } else { $frame.sub }) 'Bold'
        $label.Name = 'Label'; $label.LineStackingStrategy = 'BlockLineHeight'; $label.LineHeight = $type.labelLine
        $label.RenderTransform = New-Object Windows.Media.TranslateTransform(0, -$type.labelRaise)
        # 1 share: the weekly share in its level colour (bold 13 DIP, tabular digits) over its 2.6 DIP bar in the same
        # colour, muted when old. A pool's share leads with its short tag in the label's muted 8.6 DIP bold ("G 45%").
        # A whole-percent source appends a small muted ≈ marker only when 2 decimals are shown ([99, 100)).
        $newShare = {
            param($Share, [string]$Tag)
            $brush = Get-PantheonLevelBrush $Share.level $theme
            $whole = [bool]$Share.whole
            $value = New-TextBlock ([string]$Share.value) $type.value $brush 'Bold'
            if ($Tag -or $whole) {
                $value.Text = ''
                if ($Tag) {
                    $tagRun = New-Object Windows.Documents.Run ($Tag + [char]0x2009)
                    $tagRun.FontSize = $type.label; $tagRun.Foreground = $frame.sub
                    [void]$value.Inlines.Add($tagRun)
                }
                [void]$value.Inlines.Add((New-Object Windows.Documents.Run ([string]$Share.value)))
                if ($whole) {
                    $approxRun = New-Object Windows.Documents.Run (([string][char]0x2009) + [char]0x2248)
                    $approxRun.FontSize = $type.label; $approxRun.Foreground = $frame.sub; $approxRun.FontWeight = 'Normal'
                    [void]$value.Inlines.Add($approxRun)
                }
            }
            $value.Name = 'Value'; $value.LineStackingStrategy = 'BlockLineHeight'; $value.LineHeight = $type.valueLine
            $value.Margin = New-Object Windows.Thickness(0, $type.valueGap, 0, 0)
            [Windows.Documents.Typography]::SetNumeralAlignment($value, [Windows.FontNumeralAlignment]::Tabular)
            # HW's face: Segoe UI Variable Display where installed, else Segoe UI.
            $value.FontFamily = 'Segoe UI Variable Display, Segoe UI'; $value.TextAlignment = 'Center'; $value.TextWrapping = 'NoWrap'
            $bar = New-PantheonPillBar $Share.weekly $(if ($Share.stale) { $frame.sub } else { $brush }) ([bool]$Share.stale) ($theme.name -ne 'light')
            return @{ value = $value; bar = $bar }
        }
        $label.FontFamily = 'Segoe UI Variable Display, Segoe UI'; $label.TextAlignment = 'Center'; $label.TextWrapping = 'NoWrap'
        [void]$stack.Children.Add($label)
        $fit = New-Object Windows.Controls.Viewbox
        $fit.StretchDirection = 'DownOnly'; $fit.Child = $stack
        # The bar sits outside the Viewbox, so it spans the cell's width less HW's 8 DIP inset on each side whatever
        # the text's width.
        $inset = $type.barInset - $type.textPad
        $content = New-Object Windows.Controls.StackPanel
        $content.Name = 'CellContent'; $content.VerticalAlignment = 'Center'
        # The label's caps sit below its line's top, so the centred block is lifted a little to even the room above the
        # caps and below the bar. A negative top margin places it exactly where a bottom margin would, but shrinks
        # the cell instead of growing it: at 110 % display scale layout rounding grew a bottom margin until the cell
        # overflowed the room inside the pill's rim.
        $content.Margin = New-Object Windows.Thickness(0, -$type.lift, 0, 0)
        [void]$content.Children.Add($fit)
        if (@($metric.pools | Where-Object { $_ }).Count) {
            # An Antigravity seat: its name over 2 equal side-by-side columns, 1 per quota pool, each with its tagged
            # share and its own bar; the columns keep the 3 lines' heights, so the cell stays inside the rim.
            $columns = New-Object Windows.Controls.Primitives.UniformGrid
            $columns.Name = 'Pools'; $columns.Rows = 1; $columns.Columns = @($metric.pools).Count
            foreach ($pool in $metric.pools) {
                $part = & $newShare $pool $pool.tag
                $column = New-Object Windows.Controls.StackPanel
                $column.Name = 'Pool'; $column.Margin = New-Object Windows.Thickness($type.poolGap, 0, $type.poolGap, 0)
                $part.bar.Margin = New-Object Windows.Thickness(($inset - $type.poolGap), $type.barGap, ($inset - $type.poolGap), 0)
                [void]$column.Children.Add($part.value); [void]$column.Children.Add($part.bar)
                [void]$columns.Children.Add($column)
            }
            [void]$content.Children.Add($columns)
        } else {
            $part = & $newShare $metric ([string]$metric.tag)
            [void]$stack.Children.Add($part.value)
            $part.bar.Margin = New-Object Windows.Thickness($inset, $type.barGap, $inset, 0)
            [void]$content.Children.Add($part.bar)
        }
        $cell.Child = $content
        [void]$Ui.PillContent.Children.Add($cell)
    }
    Set-PillWidth $Ui
}
