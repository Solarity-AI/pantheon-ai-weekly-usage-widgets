# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
# Exercise the real card offscreen without starting the widget or reading user settings.
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$widget = Join-Path $Dir 'pantheon-widget.ps1'
$ast = [Management.Automation.Language.Parser]::ParseFile($widget, [ref]$null, [ref]$null)
$constants = '$script:CardXaml', '$script:PillXaml', '$script:ProductKey', '$script:Accent', '$script:Inv', '$script:Themes', '$script:Thresholds'
foreach ($statement in $ast.EndBlock.Statements) {
    if ($statement -is [Management.Automation.Language.FunctionDefinitionAst] -or
        ($statement -is [Management.Automation.Language.AssignmentStatementAst] -and $statement.Left.Extent.Text -in $constants)) {
        . ([scriptblock]::Create($statement.Extent.Text))
    }
}
. (Join-Path $Dir 'pantheon-view.ps1')
$script:ForceTheme = 'dark'
$theme = Get-ThemeBrushes
$card = New-FromXaml $script:CardXaml
$script:UI = @{}
foreach ($match in [regex]::Matches($script:CardXaml, 'x:Name="(\w+)"')) {
    $key = $match.Groups[1].Value
    $script:UI[$key] = $card.FindName($key)
}
$rootPanel = $card.Content
$card.Content = $null
$clock = [DateTime]::UtcNow
foreach ($width in 360, 1536, 2560) {
    $workHeight = switch ($width) { 360 { 712 } 1536 { 872 } 2560 { 1352 } }
    foreach ($scale in 1.0, 1.5) {
        $layout = Get-CardLayout $width ($workHeight + 88) $width $workHeight $scale
        Check "Pantheon uses the work area at $width px and scale $scale" (
            [Math]::Abs($layout.width * $layout.zoom * $scale - $width) -lt 0.01 -and
            [Math]::Abs($layout.height * $layout.zoom * $scale - $workHeight) -lt 0.01) "$($layout.width) x $($layout.height)"
    }
    $layout = Get-CardLayout $width ($workHeight + 88) $width $workHeight
    Set-CardLayout $layout
    foreach ($kind in 'sample', 'details') {
        $data = New-PantheonRenderData $kind $clock
        $script:UI.Rows.Children.Clear(); $script:UI.HeroLines.Children.Clear(); $script:UI.PaceLines.Children.Clear()
        if ($kind -eq 'sample') {
            $saved = $data.seats | Where-Object name -eq 'Atlas'
            $saved.lastRead = (ConvertTo-Unix $clock.AddHours(-2))
            $expiredWeek = $data.seats | Where-Object id -eq 'row-1'
            $expiredWeek.reset = ConvertTo-Unix $clock
            $expiredSession = $data.seats | Where-Object id -eq 'row-2'
            $expiredSession.sessionReset = ConvertTo-Unix $clock
            ($data.seats | Where-Object id -eq 'row-3').score = $null
        }
        Update-PantheonView $data $theme @{} $clock
        $frame = Get-PantheonFrame $theme.name
        $rootPanel.Measure([Windows.Size]::new(($width + 28), [double]::PositiveInfinity))
        $rootPanel.Arrange([Windows.Rect]::new($rootPanel.DesiredSize))
        $rootPanel.UpdateLayout()
        $body = $script:UI.Card
        Check "$kind fills the whole work area at $width px" (
            [Math]::Abs($body.ActualWidth * $layout.zoom - $width) -lt 1 -and
            [Math]::Abs($body.ActualHeight * $layout.zoom - $workHeight) -lt 1) "$($body.ActualWidth) x $($body.ActualHeight)"
        $footer = $script:UI.FooterText
        $bottom = $footer.TranslatePoint([Windows.Point]::new(0, $footer.ActualHeight), $rootPanel).Y
        $gap = $rootPanel.ActualHeight - $bottom
        Check "$kind footer stays on screen at $width px" ($gap -ge 0 -and $gap -le 40) $gap
        if ($kind -eq 'sample') {
            $grokButton = $script:UI.PantheonScroll.Content.Children | Where-Object Tag -eq 'row-9' | Select-Object -First 1
            $subscription = [Windows.LogicalTreeHelper]::FindLogicalNode($grokButton.Content, 'Subscription')
            $shortLimit = [Windows.LogicalTreeHelper]::FindLogicalNode($grokButton.Content, 'Session')
            $noScore = [Windows.LogicalTreeHelper]::FindLogicalNode($grokButton.Content, 'Score')
            $grokDetail = [Windows.LogicalTreeHelper]::FindLogicalNode($grokButton.Content, 'Detail')
            $grokForecast = [Windows.LogicalTreeHelper]::FindLogicalNode($grokButton.Content, 'RunsOut')
            Check "local chart pace and recent provider forecast identify their observation spans at $width px" (
                @($grokDetail.Inlines | Where-Object { $_.Text -like '*average · On pace' }).Count -eq 1 -and
                $grokForecast.ToolTip -like 'Last 2 h*Last 24 h*') $grokForecast.ToolTip
            $expectedSubscription = if ($width -eq 360) {
                @('Plan Example plan  ·  Window 7 days', 'Extra spend not offered', 'Owner cap $5.00') -join [Environment]::NewLine
            } else { 'Plan Example plan  ·  Window 7 days  ·  Extra spend not offered  ·  Owner cap $5.00  ·  Studio, Workstation, Lab' }
            Check "the Grok overview shows the plan, window, extra spend, cap source and unavailable limits at $width px" (
                $subscription.Text -eq $expectedSubscription -and
                $shortLimit.Text -eq 'not offered' -and $noScore.Text -eq 'No score' -and
                $subscription.ActualWidth -gt 0 -and $subscription.ActualHeight -gt 0) $subscription.Text
        }
        if ($kind -eq 'details') {
            $seat = $data.seats | Where-Object id -eq $script:PantheonSelected
            $detail = [Windows.LogicalTreeHelper]::FindLogicalNode($script:UI.HeroLines, 'ForecastDetail')
            $forecast = Get-PantheonForecast $seat $true (ConvertTo-Unix $clock)
            $captionNode = [Windows.LogicalTreeHelper]::FindLogicalNode($script:UI.HeroLines, 'ForecastCaption')
            Check "tapping a seat shows its 2 h and 24 h forecasts in local time at $width px" (
                $null -ne $captionNode -and $captionNode.Text -eq 'If recent use continues · local time' -and
                $detail.Text -eq $forecast.detail -and $detail.Text -match '24 h' -and $detail.Text -match '2 h' -and
                $detail.FontSize -ge 16 -and $detail.TextWrapping -eq 'Wrap') "$($captionNode.Text) | $($detail.Text)"
            $resetDetailNode = [Windows.LogicalTreeHelper]::FindLogicalNode($script:UI.HeroLines, 'RedeemableResetDetail')
            Check "tapping a seat shows its redeemable reset detail and source at $width px" (
                $null -ne $resetDetailNode -and $resetDetailNode.Text -like '*Source:*' -and $resetDetailNode.TextWrapping -eq 'Wrap') ($resetDetailNode.Text)
            if ($width -eq 360) {
                Check 'the narrow detail keeps the forecast above the chart and the score below it' (
                    $script:UI.PantheonScoreHost.Children.Count -eq 1 -and
                    $script:UI.RightCol.Children.IndexOf($script:UI.PantheonScoreHost) -gt $script:UI.RightCol.Children.IndexOf($script:UI.ChartPanel) -and
                    $script:UI.HeroLines.Children[-1].Text -like 'Chart · *') $script:UI.HeroLines.Children[-1].Text
                $days360 = $script:UI.ChartDays
                $viewer360 = $script:UI.PantheonDetailScroll
                $labelBottom360 = $days360.TranslatePoint([Windows.Point]::new(0, $days360.ActualHeight), $viewer360).Y
                Check 'narrow detail fits the entire chart and weekday axis above the fold at 360 px (#572)' (
                    $days360.Children.Count -gt 0 -and $labelBottom360 -gt 0 -and
                    $labelBottom360 -le $viewer360.ViewportHeight + 1) "$labelBottom360 of $($viewer360.ViewportHeight) DIP"
            }
            if ($width -ge 1536) {
                Check "a weekly pace warning matches the overview's amber at $width px" (
                    $script:UI.PaceBox.Background -eq $theme.pace.amber.bg -and $script:UI.PaceStatus.Foreground -eq $frame.amber) $script:UI.PaceStatus.Text
                Check "wide detail PaceBox and Limits stretch to full column width without 540/650 DIP chasms at $width px (#576)" (
                    $script:UI.PaceBox.Width -gt 600 -and $script:UI.Rows.Width -eq $script:UI.PaceBox.Width) "Pace=$($script:UI.PaceBox.Width) Rows=$($script:UI.Rows.Width)"
                $days = $script:UI.ChartDays
                $viewer = $script:UI.PantheonDetailScroll
                $labelBottom = $days.TranslatePoint([Windows.Point]::new(0, $days.ActualHeight), $viewer).Y
                Check "weekday axis is visible without scrolling at $width px" (
                    $days.Children.Count -gt 0 -and $labelBottom -gt 0 -and
                    $labelBottom + $days.Height -le $viewer.ViewportHeight + 1) "$labelBottom of $($viewer.ViewportHeight) DIP"
                Check "wide detail fits without vertical scroll and keeps at least 2 pace breakdown rows at $width px (#576)" (
                    $viewer.ScrollableHeight -le 1 -and $script:UI.PaceLines.Children.Count -ge 2) "scroll=$($viewer.ScrollableHeight) paceRows=$($script:UI.PaceLines.Children.Count)"
            }
            $limit = $script:UI.Rows.Children[0]
            $resetLabel = @($limit.Children[-1].Children | Where-Object { $_.Text -like 'Resets *' })[0]
            Check "the full reset time can wrap beside the daily trend at $width px" (
                $resetLabel.TextWrapping -eq 'Wrap' -and $resetLabel.TextTrimming -eq 'None') $resetLabel.Text
            $limitTitles = @($script:UI.Rows.Children | ForEach-Object { $_.Children[0].Children[1].Text })
            Check "Claude detail view shows both Week · all models and Week · Fable at $width px" (
                $limitTitles[0] -eq 'Week · all models' -and $limitTitles[1] -eq 'Week · Fable') ($limitTitles -join ' | ')
            Check "limit and pace details contain no progress bars at $width px" (
                @($limit.Children | Where-Object { $_ -is [Windows.Controls.DockPanel] }).Count -eq $limit.Children.Count -and
                $null -eq $script:UI.PaceBarHost.Child) $limit.Children.Count
            $chipBrush = $limit.Children[0].Children[0].Child.Foreground
            Check "nearly full (99.72%) weekly limit row chip stays orange on Pantheon detail at $width px" (
                $chipBrush -eq $theme.orangeChipB) ([string]$chipBrush)
            $legendRuns = @($script:UI.ChartLegend.Inlines)
            $fcSwatch = if ($legendRuns.Count -ge 6) { $legendRuns[4].Foreground } else { $null }
            Check "projected exhaustion chart forecast legend uses amber rather than red on Pantheon at $width px (#576)" (
                $fcSwatch -eq $frame.amber -and $fcSwatch -ne $theme.redB) ([string]$fcSwatch)
            $yTicks = @($script:UI.Chart.Children | Where-Object { $_ -is [Windows.Controls.TextBlock] })
            $yTops = @($yTicks | ForEach-Object { [Windows.Controls.Canvas]::GetTop($_) })
            $ySpaced = ($yTicks.Count -eq 4) -and ($yTops[1] - $yTops[0] -ge 14) -and ($yTops[2] - $yTops[1] -ge 14) -and ($yTops[3] - $yTops[2] -ge 14)
            $yFullOpacity = @($yTicks | Where-Object { $_.Opacity -lt 0.99 }).Count -eq 0
            Check "chart shows all 4 Y-axis labels (100/75/50/25%) at full contrast without overlap at $width px (#572)" (
                $ySpaced -and $yFullOpacity) ("count=$($yTicks.Count) tops=" + ($yTops -join ','))
            $darkChartH = $script:ChartH
            $script:ForceTheme = 'light'; $lightTheme = Get-ThemeBrushes
            $script:UI.Rows.Children.Clear(); $script:UI.HeroLines.Children.Clear(); $script:UI.PaceLines.Children.Clear()
            Update-PantheonView $data $lightTheme @{} $clock
            $lightChartH = $script:ChartH
            $script:ForceTheme = 'dark'
            $lightGreenChipHex = ('#{0:X2}{1:X2}{2:X2}' -f $lightTheme.greenChipB.Color.R, $lightTheme.greenChipB.Color.G, $lightTheme.greenChipB.Color.B)
            $lightGreenRatio = Get-ContrastRatio $lightGreenChipHex '#DCEBEA'
            Check "light detail green chip text reaches 4.5:1 over its tinted pill at $width px (#576)" ($lightGreenRatio -ge 4.5) "$lightGreenChipHex ratio=$([Math]::Round($lightGreenRatio, 2))"
            Check "first-pass dark and second-pass light detail renders compute identical chart height at $width px (#576)" (
                [Math]::Abs($darkChartH - $lightChartH) -le 1) "dark=$darkChartH light=$lightChartH"
        } elseif ($width -eq 360) {
            Check 'card border does not clip its DropShadowEffect to square corner wedges' (-not $script:UI.Card.ClipToBounds) "$($script:UI.Card.ClipToBounds)"
            Check 'all account fields scroll within the narrow work area' ($script:UI.PantheonScroll.ScrollableHeight -gt 0) $script:UI.PantheonScroll.ScrollableHeight
            Check 'narrow overview keeps its footer divider and bottom scroll fade (#494)' (
                $script:UI.Divider.Visibility -eq 'Visible' -and $null -ne $script:UI.PantheonScroll.OpacityMask) "$($script:UI.Divider.Visibility)"
            # Under the name each metric keeps its label and fits inside the row.
            $wrapRow = @($script:UI.PantheonScroll.Content.Children | Where-Object { $_ -is [Windows.Controls.Button] -and $_.Tag -eq 'row-3' })[0]
            $narrowMarkCentre = $script:UI.CardMark.TranslatePoint([Windows.Point]::new($script:UI.CardMark.ActualWidth / 2, 0), $script:UI.Card.Child).X
            $narrowDot = [Windows.LogicalTreeHelper]::FindLogicalNode($wrapRow.Content, 'Dot')
            $narrowDotCentre = $narrowDot.TranslatePoint([Windows.Point]::new($narrowDot.ActualWidth / 2, 0), $script:UI.Card.Child).X
            Check 'narrow row dot centres on the logo dot column' ([Math]::Abs($narrowMarkCentre - $narrowDotCentre) -le 1) "$narrowMarkCentre/$narrowDotCentre"
            $nameLine = [Windows.LogicalTreeHelper]::FindLogicalNode($wrapRow.Content, 'Weekly').Parent
            Check 'the narrow header labels weekly use without shrinking the percentage' (
                $nameLine.Children[1].Text -eq 'Weekly' -and $nameLine.Children[0].FontSize -ge 19 -and
                $nameLine.Children[0].VerticalAlignment -eq 'Top' -and $nameLine.Children[1].VerticalAlignment -eq 'Top') $nameLine.Children[1].Text
            $wrapPanel = [Windows.LogicalTreeHelper]::FindLogicalNode($wrapRow.Content, 'Reset').Parent.Parent
            $textOf = { param($tb) if ($tb.Inlines.Count -gt 1) { (@($tb.Inlines | ForEach-Object { $_.Text }) -join '') } else { $tb.Text } }
            $wrapPairs = @($wrapPanel.Children | ForEach-Object { (@($_.Children | ForEach-Object { & $textOf $_ }) -join ' ') })
            $wrapSeat = $data.seats | Where-Object id -eq 'row-3'
            $pairRight = @($wrapPanel.Children | ForEach-Object { $_.TranslatePoint([Windows.Point]::new($_.ActualWidth, 0), $wrapRow).X } | Measure-Object -Maximum).Maximum
            Check 'the narrow row keeps recent use together and includes both forecast fields' (
                ($wrapPairs -join ' | ') -eq ('Resets ' + (Format-PantheonTime $wrapSeat.reset 'ddd HH:mm') +
                    ' | No score | Last 6 h 0% 24 h 8% | Runs out (2 h pace) ✅ lasts to reset | Before reset On track | 5-hour 0% | Reset credits –')) ($wrapPairs -join ' | ')
            Check 'the full forecast fits a narrow row with no sideways scroll' (
                $pairRight -le $wrapRow.ActualWidth + 0.5 -and $script:UI.PantheonScroll.ScrollableWidth -eq 0 -and
                @($wrapPanel.Children | ForEach-Object { $_.Children } | Where-Object { $_.ActualWidth + $_.Margin.Left + $_.Margin.Right + 0.5 -lt $_.DesiredSize.Width }).Count -eq 0) "$pairRight of $($wrapRow.ActualWidth)"
            # A narrow sub-line breaks before the age, so no line ends in a dangling " · "; the reset moved to its own
            # place on the line with the 5-hour share and score (#505).
            $narrowRow = @($script:UI.PantheonScroll.Content.Children | Where-Object { $_ -is [Windows.Controls.Button] -and $_.Tag -eq 'row-3' })[0]
            $narrowInlines = @([Windows.LogicalTreeHelper]::FindLogicalNode($narrowRow.Content, 'Detail').Inlines)
            $breakAt = [array]::FindIndex($narrowInlines, [Predicate[object]] { param($x) $x -is [Windows.Documents.LineBreak] })
            $narrowText = (@($narrowInlines | ForEach-Object { $_.Text }) -join '')
            Check 'the narrow sub-line puts machine and pace on line 1 and the age on line 2, no reset' (
                $breakAt -gt 0 -and $narrowInlines[$breakAt - 1].Text -eq 'On pace' -and $narrowInlines[$breakAt + 1].Text -like 'read*' -and
                $narrowText -notmatch 'resets') $narrowText
            $narrowReset = [Windows.LogicalTreeHelper]::FindLogicalNode($narrowRow.Content, 'Reset')
            $narrowSeat = $data.seats | Where-Object id -eq 'row-3'
            $narrowPair = @($narrowReset.Parent.Children | ForEach-Object { $_.Text }) -join ' '
            Check 'the narrow row shows "Resets Fri 09:51" on the line with the 5-hour share and score' (
                $narrowPair -eq ('Resets ' + (Format-PantheonTime $narrowSeat.reset 'ddd HH:mm')) -and
                $narrowReset.Parent.Parent -eq [Windows.LogicalTreeHelper]::FindLogicalNode($narrowRow.Content, 'Session').Parent.Parent) $narrowPair
        } else {
            $list = $script:UI.PantheonScroll.Content
            $headers = ($list.Children[0].Children | ForEach-Object { $_.Text }) -join '|'
            Check "10 columns including the redeemable Reset column last at $width px" ($headers -eq 'ACCOUNT|WEEKLY|RESETS|LAST 6 H|LAST 24 H|RUNS OUT (2 H)|BEFORE RESET|5-HOUR|SCORE|RESET CREDITS') $headers
            $buttons = @($list.Children | Where-Object { $_ -is [Windows.Controls.Button] })
            $cell = { param($Row, [string]$Name) [Windows.LogicalTreeHelper]::FindLogicalNode($Row, $Name) }
            $textOf = { param($tb) if ($tb.Inlines.Count -gt 1) { (@($tb.Inlines | ForEach-Object { $_.Text }) -join '') } else { $tb.Text } }
            $savedRow = ($buttons | Where-Object Tag -eq 'row-0').Content
            $zeroRow = ($buttons | Where-Object Tag -eq 'row-3').Content
            $endedRow = ($buttons | Where-Object Tag -eq 'row-1').Content
            $sessionRow = ($buttons | Where-Object Tag -eq 'row-2').Content
            Check "a redraw expires each window independently at $width px" (
                (& $textOf (& $cell $endedRow 'Weekly')) -eq 'Waiting' -and (& $textOf (& $cell $endedRow 'Session')) -eq 'Stale' -and
                (& $textOf (& $cell $sessionRow 'Weekly')) -eq '58%' -and (& $textOf (& $cell $sessionRow 'Session')) -eq 'Waiting' -and
                $expiredWeek.weekly -eq 78.35 -and $expiredSession.fiveHour -eq 9.20) (& $textOf (& $cell $sessionRow 'Weekly'))
            $savedDetail = ((@((& $cell $savedRow 'Detail').Inlines) | ForEach-Object { $_.Text }) -join '').Replace([string][char]0x00A0, ' ')
            Check "saved weekly percentage keeps its age and omits pace at $width px" (
                (& $textOf (& $cell $savedRow 'Weekly')) -eq '99.72%' -and (& $cell $savedRow 'Weekly').Foreground -eq $frame.orange -and
                $savedDetail -eq ('Studio · no fresh reading since ' + (Format-PantheonTime $saved.lastRead 'ddd HH:mm')) -and
                $savedDetail -notmatch 'pace|fast|close') $savedDetail
            $freshDetail = & $cell $zeroRow 'Detail'
            $freshText = ((@($freshDetail.Inlines) | ForEach-Object { $_.Text }) -join '').Replace([string][char]0x00A0, ' ')
            $paceRun = @($freshDetail.Inlines | Where-Object { $_.Text -eq 'On pace' })
            Check "a fresh row's sub-line holds machine, pace in its status colour and age, no reset, at $width px" (
                $freshText -eq 'Studio · On pace · read 4m ago' -and $freshText -notmatch 'resets' -and $paceRun.Count -eq 1 -and
                $paceRun[0].Foreground -eq (Get-PantheonFrame $theme.name).sub) $freshText
            Check "missing and zero 5-hour readings stay distinct: a stale reading, a measured 0% at $width px" (
                (& $textOf (& $cell $savedRow 'Session')) -eq 'Stale' -and (& $textOf (& $cell $zeroRow 'Session')) -eq '0%' -and
                (& $cell $savedRow 'Session').Foreground -eq $frame.sub -and
                (& $cell $zeroRow 'Session').Foreground -eq $frame.sub) (& $textOf (& $cell $zeroRow 'Session'))
            # The Resets column (#505): each seat's own weekly reset in local time as "Fri 09:51", 16 DIP semibold in the
            # neutral text colour; a passed or unknown reset says Waiting.
            $badResets = @($buttons | ForEach-Object {
                $seat = $data.seats | Where-Object id -eq $_.Tag
                $r = & $cell $_.Content 'Reset'
                $known = $null -ne $seat.reset -and $seat.reset -gt (ConvertTo-Unix $clock)
                $want = if ($known) { Format-PantheonTime $seat.reset 'ddd HH:mm' } else { 'Waiting' }
                $brush = if ($known) { $frame.fg } else { $frame.sub }
                if ($r.Text -ne $want -or $r.Foreground -ne $brush -or $r.FontSize -ne 16 -or $r.FontWeight -ne [Windows.FontWeights]::SemiBold -or
                    ($known -and $r.Text -notmatch '^\S{2,4} \d{2}:\d{2}$')) { "$($_.Tag) $($r.Text)" }
            })
            Check "each row's Resets cell is its weekly reset as ddd HH:mm, 16 DIP semibold neutral at $width px" ($badResets.Count -eq 0) ($badResets -join ', ')
            Check "a passed weekly reset waits for a new reading at $width px" (
                (& $cell $endedRow 'Reset').Text -eq 'Waiting' -and (& $cell $endedRow 'Reset').Foreground -eq $frame.sub) (& $cell $endedRow 'Reset').Text
            $numbers = @('Weekly','Reset','Last6h','Last24h','Session','Score' | ForEach-Object { & $cell $savedRow $_ })
            Check "numbers line up by place, all bold, the larger weekly share leads at $width px" (
                @($numbers | Where-Object { $_.TextAlignment -eq 'Right' }).Count -eq 6 -and
                @($numbers[0, 2, 3, 4, 5] | Where-Object { $_.FontWeight -ne [Windows.FontWeights]::Bold }).Count -eq 0 -and
                $numbers[0].FontSize -gt $numbers[2].FontSize -and @($numbers[2..5] | Where-Object { $_.FontSize -ne 16 }).Count -eq 0) ($numbers.FontSize -join ',')
            $badForecasts = @(foreach ($button in $buttons) {
                $seat = $data.seats | Where-Object id -eq $button.Tag
                $fresh = $button.Tag -notin 'row-0','row-1'
                $forecast = Get-PantheonForecast $seat $fresh (ConvertTo-Unix $clock)
                $run = & $cell $button.Content 'RunsOut'
                $lead = & $cell $button.Content 'BeforeReset'
                $expectedBrush = if ($forecast.warning) { $frame.amber } else { $frame.sub }
                if ($run.Text -ne $forecast.runsOut -or $lead.Text -ne $forecast.beforeReset -or
                    $run.FontSize -lt 16 -or $lead.FontSize -lt 16 -or $lead.Foreground -ne $expectedBrush -or
                    $run.ToolTip -ne $forecast.detail -or $lead.ToolTip -ne $forecast.detail) { $button.Tag }
            })
            Check "every forecast cell matches its seat, hover detail and warning colour at $width px" (
                $badForecasts.Count -eq 0) ($badForecasts -join ', ')
            Check "idle, short-history and expired rows have distinct forecasts at $width px" (
                (& $cell $zeroRow 'RunsOut').Text -eq '✅ lasts to reset' -and
                (& $cell $sessionRow 'RunsOut').Text.StartsWith('~') -and (& $cell $sessionRow 'BeforeReset').Foreground -eq $frame.amber -and
                (& $cell $savedRow 'RunsOut').Text -eq 'Stale' -and (& $cell $endedRow 'BeforeReset').Text -eq 'Stale') ''
            # Last 6 h and Last 24 h: whole numbers (except [99, 100) cut to 2 decimals), neutral text (an amount, never
            # a level colour); a 0% is muted; an unknown span says why; ≈ is dropped for whole numbers.
            $kronosRow = ($buttons | Where-Object { (& $cell $_.Content 'Account').Text -eq 'Kronos' }).Content
            $levelBrushes = @($frame.green, $frame.amber, $frame.orange, $frame.red)
            $recentBad = @($buttons | ForEach-Object {
                $seat = $data.seats | Where-Object id -eq $_.Tag
                $live = $_.Tag -ne 'row-0' -and $_.Tag -ne 'row-1'
                foreach ($pair in @(@('Last6h', $seat.last6h), @('Last24h', $seat.last24h))) {
                    $c = & $cell $_.Content $pair[0]
                    $shown = & $textOf $c
                    $value = if ($live) { $pair[1] }
                    $want = if ($null -eq $value) { if ($live) { 'No history' } else { 'Stale' } } else { (Format-QuotaPercent $value ([double]::PositiveInfinity)) + $(if ($seat.weeklyWhole -and (Test-QuotaPercentDecimal $value ([double]::PositiveInfinity))) { ([string][char]0x2009) + [char]0x2248 } else { '' }) }
                    $brush = if ($null -eq $value -or $value -eq 0) { $frame.sub } else { $frame.fg }
                    if ($shown -ne $want -or $c.Foreground -ne $brush -or $c.Foreground -in $levelBrushes -or -not $c.ToolTip -or
                        ($null -ne $value -and $shown -notmatch '^\d+(?:\.\d{2})?%(\u2009\u2248)?$')) { "$($_.Tag) $($pair[0]) $shown vs $want" }
                } })
            Check "each row shows its last 6 and 24 hours as whole percents (2 decimals only in [99, 100)) in neutral text at $width px" ($recentBad.Count -eq 0) ($recentBad -join ', ')
            Check "a 0%, whole-percent without ≈ below 99 and an unknown span stay distinct, and tooltips say why, at $width px" (
                (& $textOf (& $cell $zeroRow 'Last6h')) -eq '0%' -and (& $textOf (& $cell $zeroRow 'Last24h')) -eq '8%' -and
                (& $textOf (& $cell $kronosRow 'Weekly')) -eq '34%' -and
                $null -eq (& $cell $kronosRow 'Weekly').ToolTip -and
                (& $textOf (& $cell $kronosRow 'Last6h')) -eq '3%' -and (& $textOf (& $cell $kronosRow 'Last24h')) -eq 'No history' -and
                (& $cell $kronosRow 'Last6h').ToolTip -eq '3% of the weekly limit used in the last 6 hours' -and
                (& $cell $kronosRow 'Last24h').ToolTip -like 'Readings for this limit start less than 24 h ago*' -and
                (& $cell $zeroRow 'Last24h').ToolTip -eq '8% of the weekly limit used in the last 24 hours') (& $cell $kronosRow 'Last6h').ToolTip
            Check "a saved or ended week shows no recent use, a stale label and its reason, at $width px" (
                (& $textOf (& $cell $savedRow 'Last6h')) -eq 'Stale' -and (& $textOf (& $cell $savedRow 'Last24h')) -eq 'Stale' -and
                (& $textOf (& $cell $endedRow 'Last6h')) -eq 'Stale' -and (& $cell $savedRow 'Last6h').ToolTip -like 'No current reading*' -and
                $saved.last6h -eq 9.42 -and $expiredWeek.last24h -eq 18.62) (& $cell $savedRow 'Last6h').ToolTip
            $poolRows = @($buttons | Where-Object { (& $cell $_.Content 'Account').Text -like 'Hyperion*' })
            Check "each Hyperion pool keeps its whole weekly percentage below 99 at $width px" (
                $poolRows.Count -eq 2 -and (& $textOf (& $cell $poolRows[0].Content 'Weekly')) -eq '39%' -and
                (& $textOf (& $cell $poolRows[1].Content 'Weekly')) -eq '31%') $poolRows.Count
            Check "each Hyperion pool shows its own whole last 6 and 24 hours at $width px" (
                (& $textOf (& $cell $poolRows[0].Content 'Last6h')) -eq '3%' -and (& $textOf (& $cell $poolRows[0].Content 'Last24h')) -eq '11%' -and
                (& $textOf (& $cell $poolRows[1].Content 'Last6h')) -eq '2%' -and (& $textOf (& $cell $poolRows[1].Content 'Last24h')) -eq '9%') (& $textOf (& $cell $poolRows[0].Content 'Last6h'))
            $poolResets = @($poolRows | ForEach-Object { $seat = $data.seats | Where-Object id -eq $_.Tag
                ,@((& $cell $_.Content 'Reset').Text, (Format-PantheonTime $seat.reset 'ddd HH:mm')) })
            Check "each Hyperion pool shows its own pool's weekly reset at $width px" (
                $poolResets[0][0] -eq $poolResets[0][1] -and $poolResets[1][0] -eq $poolResets[1][1] -and
                $poolResets[0][0] -ne $poolResets[1][0]) (($poolResets | ForEach-Object { $_[0] }) -join ' / ')
            $poolDots = @($poolRows | ForEach-Object { [string](& $cell $_.Content 'Dot').Fill })
            $allDots = @($buttons | ForEach-Object { ([string](& $cell $_.Content 'Dot').Fill).Substring(3) } | Sort-Object -Unique)
            Check "both Hyperion pools share their account's hue, every hue an HW hue at $width px" (
                $poolDots[0] -eq $poolDots[1] -and @($allDots | Where-Object { "#$_" -notin $script:PantheonHues }).Count -eq 0 -and
                $allDots.Count -ge 5) ($allDots -join ',')
            $savedScore = $saved.score
            $scoreCell = & $cell $savedRow 'Score'
            Check "the score column shows today's score in its 80/50 band at $width px" (
                $scoreCell.Text -eq [string]$savedScore.score -and
                $scoreCell.Foreground -eq (Get-PantheonLevelBrush (Get-PantheonScoreLevel $savedScore) $theme) -and
                $scoreCell.ToolTip -like "Score today $($savedScore.score) of 100*") $scoreCell.Text
            Check "a seat without a score says No score at $width px" (
                (& $cell $zeroRow 'Score').Text -eq 'No score' -and (& $cell $zeroRow 'Score').Foreground -eq $frame.sub) (& $cell $zeroRow 'Score').Text
            Check "both Hyperion pools show their shared seat score at $width px" (
                (& $cell $poolRows[0].Content 'Score').Text -eq (& $cell $poolRows[1].Content 'Score').Text -and
                (& $cell $poolRows[0].Content 'Score').Text -match '^[0-9]+$') (& $cell $poolRows[0].Content 'Score').Text
            $polarisRow = ($buttons | Where-Object { (& $cell $_.Content 'Account').Text -eq 'Polaris' }).Content
            $lyraRow = ($buttons | Where-Object { (& $cell $_.Content 'Account').Text -eq 'Lyra' }).Content
            $polarisRr = & $cell $polarisRow 'RedeemableReset'
            $zeroRr = & $cell $zeroRow 'RedeemableReset'
            $lyraRr = & $cell $lyraRow 'RedeemableReset'
            $kronosRr = & $cell $kronosRow 'RedeemableReset'
            Check "Reset column shows count in green, an en-dash for none and a label for an unsupported limit, and ? for unreadable with source tooltips at $width px" (
                $polarisRr.Text -eq '1' -and $polarisRr.Foreground -eq $frame.green -and $polarisRr.ToolTip -like '*expires*Codex wham/rate-limit-reset-credits*' -and
                $zeroRr.Text -eq ([string][char]0x2013) -and $zeroRr.Foreground -eq $frame.sub -and $zeroRr.ToolTip -like '*Claude api/oauth/usage (cedar_ember)*' -and
                $kronosRr.Text -eq 'not offered' -and $kronosRr.Foreground -eq $frame.sub -and $kronosRr.ToolTip -like '*xAI Grok has no redeemable weekly resets*' -and
                $lyraRr.Text -eq '?' -and $lyraRr.Foreground -eq $frame.sub -and $lyraRr.ToolTip -like '*cannot be read*cedar_ember*') "$($polarisRr.Text)/$($zeroRr.Text)/$($lyraRr.Text)"
            $rowHeights = @($buttons | ForEach-Object { $_.ActualHeight })
            Check "rows are at least 52 DIP tall at $width px" (($rowHeights | Measure-Object -Minimum).Minimum -ge 52) (($rowHeights | Measure-Object -Minimum).Minimum)
            $rimStops = @($script:UI.Card.BorderBrush.GradientStops | ForEach-Object { ([string]$_.Color).Substring(3) })
            Check "the card wears HW's 1.5 DIP rainbow rim, cyan to orange, and a 16 DIP radius at $width px" (
                $script:UI.Card.BorderBrush -is [Windows.Media.LinearGradientBrush] -and $script:UI.Card.BorderThickness.Left -eq 1.5 -and
                $rimStops[0] -eq '22D3EE' -and $rimStops[-1] -eq 'FB923C' -and $rimStops.Count -ge 5 -and
                $script:UI.Card.CornerRadius.TopLeft -eq 16) ($rimStops -join ',')
            # Measure each column's content: Account is sized to Dot + longest account name (not the wrapped sub-line),
            # freeing width for the value columns (Reset first).
            $grid = $list.Children[0]
            $defs = @($grid.ColumnDefinitions | ForEach-Object { $_.ActualWidth })
            $accountNameWidths = @($buttons | ForEach-Object {
                $a = & $cell $_.Content 'Account'
                $a.Measure([Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity)); 22.0 + $a.DesiredSize.Width })
            $longestName = ($accountNameWidths | Measure-Object -Maximum).Maximum
            Check "the account column fits its longest account name plus compact room (never inflated by sub-line) at $width px" (
                [Math]::Abs($defs[0] - [Math]::Ceiling($longestName + 18 / ($script:PantheonScale * $layout.zoom))) -le 1) "$($defs[0]) for $longestName"
            # Vega (row-4) has Fable > all models, so its Weekly cell carries a Fable tag beside the percentage.
            $vegaRow = ($buttons | Where-Object Tag -eq 'row-4').Content
            $vegaWeekly = & $cell $vegaRow 'Weekly'
            $vegaTag = [Windows.LogicalTreeHelper]::FindLogicalNode($vegaWeekly, 'LimitTag')
            $atlasTag = [Windows.LogicalTreeHelper]::FindLogicalNode((& $cell $savedRow 'Weekly'), 'LimitTag')
            Check "Claude Fable-leading row shows Fable tag beside percentage, all-models-leading omits it, at $width px" (
                $null -ne $vegaTag -and $vegaTag.Child.Text -eq 'Fable' -and $vegaWeekly.ToolTip -like 'Fable weekly limit*' -and
                $null -eq $atlasTag) ($vegaWeekly.ToolTip)
            $arrowRight = @($buttons | ForEach-Object { $a = & $cell $_.Content 'Arrow'
                $a.TranslatePoint([Windows.Point]::new($a.ActualWidth, 0), $grid).X } | Measure-Object -Minimum).Minimum
            Check "the forecast and Reset columns have room and the arrow ends at the row's right edge at $width px" (
                $defs.Count -eq 11 -and $defs[5] -gt $defs[1] -and $defs[9] -ge 72 -and $defs[-1] -ge 28 -and
                [Math]::Abs(($defs | Measure-Object -Sum).Sum - $grid.ActualWidth) -lt 1 -and
                [Math]::Abs($arrowRight - $grid.ActualWidth) -le 1) ($defs -join ',')
            # The rows' rules run from edge to edge of the card: no outer margin passes 48 screen pixels (the card's
            # 20 DIP padding and hairline included) and the 2 sides match.
            $ruleLeft = $buttons[0].TranslatePoint([Windows.Point]::new(0, 0), $script:UI.Card).X * $layout.zoom
            $ruleRight = ($script:UI.Card.ActualWidth - $buttons[0].TranslatePoint([Windows.Point]::new($buttons[0].ActualWidth, 0), $script:UI.Card).X) * $layout.zoom
            Check "the overview fills the card's width, no outer margin over 48 px, at $width px" (
                $ruleLeft -le 48 -and $ruleRight -le 48 -and [Math]::Abs($ruleLeft - $ruleRight) -le 2) "$([Math]::Round($ruleLeft)) / $([Math]::Round($ruleRight)) px"
            $rowWidth = $buttons[0].Content.ActualWidth
            Check "the columns abut and fill the row, no gap between adjacent columns, at $width px" (
                [Math]::Abs(($defs | Measure-Object -Sum).Sum - $rowWidth) -lt 4) "$(($defs | Measure-Object -Sum).Sum) of $rowWidth"
            $toScreen = $layout.zoom * $script:PantheonScale
            $extent = { param([string]$Name)
                $boxes = @($buttons | ForEach-Object { $e = & $cell $_.Content $Name
                    $x = $e.TranslatePoint([Windows.Point]::new(0, 0), $grid).X; ,@($x, ($x + $e.ActualWidth)) })
                ,@(($boxes | ForEach-Object { $_[0] } | Measure-Object -Minimum).Minimum, ($boxes | ForEach-Object { $_[1] } | Measure-Object -Maximum).Maximum) }
            $accountEnd = @($buttons | ForEach-Object { $a = & $cell $_.Content 'Account'
                $a.TranslatePoint([Windows.Point]::new(0, 0), $grid).X + $a.DesiredSize.Width } | Measure-Object -Maximum).Maximum
            $spans = @((& $extent 'Weekly'), (& $extent 'Reset'), (& $extent 'Last6h'), (& $extent 'Last24h'), (& $extent 'RunsOut'), (& $extent 'BeforeReset'), (& $extent 'Session'), (& $extent 'Score'), (& $extent 'RedeemableReset'), (& $extent 'Arrow'))
            # Each header ends exactly on its values' right edge (#457), and the account text, the 9 value blocks and
            # their headers sit at most 160 screen pixels apart.
            $heads = @($grid.Children | Where-Object { [Windows.Controls.Grid]::GetColumn($_) -in 1..9 } |
                Sort-Object { [Windows.Controls.Grid]::GetColumn($_) } | ForEach-Object {
                    $x = $_.TranslatePoint([Windows.Point]::new(0, 0), $grid).X; ,@($x, ($x + $_.ActualWidth)) })
            $headOff = @(0..8 | ForEach-Object { [Math]::Round(($heads[$_][1] - $spans[$_][1]) * $toScreen, 1) })
            Check "each column header ends exactly on its values' right edge at $width px" (
                $heads.Count -eq 9 -and @($headOff | Where-Object { [Math]::Abs($_) -gt 0.5 }).Count -eq 0) ('header minus values ' + ($headOff -join ', ') + ' px')
            $blockLeft = @(0..8 | ForEach-Object { [Math]::Min($heads[$_][0], $spans[$_][0]) })
            $wideGaps = @(($blockLeft[0] - $accountEnd)) + @(1..8 | ForEach-Object { $blockLeft[$_] - $spans[$_ - 1][1] }) |
                ForEach-Object { [Math]::Round($_ * $toScreen) }
            Check "no 2 adjacent columns' content sits over 160 px apart at $width px" (
                @($wideGaps | Where-Object { $_ -gt 160 }).Count -eq 0) ('gaps ' + ($wideGaps -join ', ') + ' px')
            $gaps = @(($spans[0][0] - $accountEnd)) + @(1..9 | ForEach-Object { $spans[$_][0] - $spans[$_ - 1][1] }) |
                ForEach-Object { [Math]::Round($_ * $toScreen) }
            $betweenValues = @($gaps[1..8] | Measure-Object -Minimum -Maximum)[0]
            Check "value columns give each pair of neighbours equal breathing room at $width px" (
                @($gaps | Where-Object { $_ -lt 8 }).Count -eq 0 -and
                $betweenValues.Maximum - $betweenValues.Minimum -le 2) ('content gaps ' + ($gaps -join ', ') + ' px')
            $cut = @($buttons | ForEach-Object { $row = $_.Content
                foreach ($name in 'Account', 'Weekly', 'Reset', 'Last6h', 'Last24h', 'RunsOut', 'BeforeReset', 'Session', 'Score', 'RedeemableReset') { $e = & $cell $row $name
                    $e.Measure([Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity))
                    if ($e.DesiredSize.Width -gt $e.ActualWidth + 0.5) { "$($_.Tag) $name" } } })
            Check "no name or value is cut at $width px" ($cut.Count -eq 0) ($cut -join ', ')
            $clipped = @($buttons | Where-Object {
                $detail = & $cell $_.Content 'Detail'
                $detail.TextTrimming -ne 'None' -or $detail.ActualHeight -gt $_.ActualHeight })
            Check "wrapped sub-lines never truncate with ellipsis or overflow their row at $width px" ($clipped.Count -eq 0) $clipped.Count
            $viewer = $script:UI.PantheonScroll
            $lastBottom = $buttons[-1].TranslatePoint([Windows.Point]::new(0, $buttons[-1].ActualHeight), $viewer).Y
            $footerTop = $script:UI.FooterText.TranslatePoint([Windows.Point]::new(0, 0), $viewer).Y
            Check "the last row draws the same rule and the footer sits right under it at $width px" (
                [Math]::Abs($viewer.ViewportHeight - $lastBottom) -le 2 -and $buttons[-1].BorderThickness.Bottom -eq 1 -and
                $script:UI.Divider.Visibility -eq 'Collapsed' -and $footerTop - $lastBottom -le 14) "$lastBottom of $($viewer.ViewportHeight), footer at $footerTop"
            Check "the footer text reads at WCAG AA at $width px" (
                $script:UI.FooterText.Foreground -eq $frame.sub) ([string]$script:UI.FooterText.Foreground)
            $reds = @($buttons | ForEach-Object {
                $row = $_.Content
                foreach ($name in 'Weekly','Reset','Last6h','Last24h','RunsOut','BeforeReset','Session','Score','RedeemableReset') { if ((& $cell $row $name).Foreground -eq $frame.red) { "$($_.Tag) $name" } }
                foreach ($run in @((& $cell $row 'Detail').Inlines)) { if ($run.Foreground -eq $frame.red) { "$($_.Tag) pace" } }
            })
            Check "no red on the overview while no limit is reached at $width px" ($reds.Count -eq 0) ($reds -join ', ')
            # Every share is in its level colour (a zero share or missing value muted); only "Too fast" and "Cutting close" are amber words.
            $offRamp = @($buttons | ForEach-Object {
                $row = $_.Content
                foreach ($name in 'Weekly','Session') {
                    $c = & $cell $row $name
                    $raw = (& $textOf $c) -replace ('\u2009\u2248$'), ''
                    $want = if ($raw -in 'Stale','Waiting','not offered','0%') { $frame.sub } else { Get-PantheonLevelBrush (Get-PantheonLevel ([double]::Parse($raw.TrimEnd('%'), [Globalization.CultureInfo]::InvariantCulture))) $theme }
                    if ($c.Foreground -ne $want) { "$($_.Tag) $name" }
                }
            })
            $amberRuns = @($buttons | ForEach-Object { @((& $cell $_.Content 'Detail').Inlines) | Where-Object { $_.Foreground -eq $frame.amber } | ForEach-Object { $_.Text } })
            Check "shares in their level colour, the pace word amber only when fast or close at $width px" (
                $offRamp.Count -eq 0 -and @($amberRuns | Where-Object { $_ -ne 'Too fast' -and $_ -ne 'Cutting close' }).Count -eq 0) (($offRamp + $amberRuns) -join ', ')
            $chip = $script:UI.PlanBadge
            $chipGap = $script:UI.Card.Child.ActualWidth - $chip.TranslatePoint([Windows.Point]::new($chip.ActualWidth, 0), $script:UI.Card.Child).X
            Check "the header chip ends where the rows' rules end, inside the card at $width px" (
                [Math]::Abs($chipGap) -le 1 -and $chip.TranslatePoint([Windows.Point]::new($chip.ActualWidth, 0), $script:UI.Card).X -le $script:UI.Card.ActualWidth - 20) $chipGap
            # The logo dot's centre sits on the rows' dot column; the footer starts at that column's left edge.
            $mark = $script:UI.CardMark
            $markCentre = $mark.TranslatePoint([Windows.Point]::new($mark.ActualWidth / 2, 0), $script:UI.Card.Child).X
            $rowDot = & $cell $buttons[0].Content 'Dot'
            $dotCentre = $rowDot.TranslatePoint([Windows.Point]::new($rowDot.ActualWidth / 2, 0), $script:UI.Card.Child).X
            $dotLeft = $rowDot.TranslatePoint([Windows.Point]::new(0, 0), $script:UI.Card.Child).X
            $footerLeft = $script:UI.FooterText.TranslatePoint([Windows.Point]::new(0, 0), $script:UI.Card.Child).X
            Check "the title, rows and footer share 1 left edge at $width px" (
                [Math]::Abs($markCentre - $dotCentre) -le 1 -and [Math]::Abs($footerLeft - $dotLeft) -le 1) "$markCentre/$dotCentre, $footerLeft/$dotLeft"
        }
        if ($kind -eq 'sample') {
            $script:PantheonSelected = 'row-9'
            $script:UI.HeroLines.Children.Clear()
            Update-PantheonView $data $theme @{} $clock
            $detailSubscription = [Windows.LogicalTreeHelper]::FindLogicalNode($script:UI.HeroLines, 'Subscription')
            $details = @($script:UI.HeroLines.Children | ForEach-Object { $_.Text })
            $balanceAndLimits = if ($width -eq 360) {
                $detailSubscription.Text -like '*Owner cap $5.00  ·  Prepaid $2.50' -and $details -contains 'Session and reset credits not offered'
            } else { $details -contains 'Prepaid balance $2.50' -and $details -contains 'Session limit not offered' }
            Check "the Grok detail distinguishes prepaid balance, missing spend and an unsupported session at $width px" (
                $detailSubscription.Text -like '*Extra spend not offered*' -and $balanceAndLimits) $detailSubscription.Text
        }
    }
}
# A stale row names a weekday, and "Mon" and "Wed" are wide enough to wrap its line once more (#713). The overview must
# fit the laptop card without a scroll bar on each day of the week, not only on the day the tests run.
$laptop = Get-CardLayout 1536 960 1536 872
Set-CardLayout $laptop
$tooTall = @(foreach ($day in 0..6) {
    $then = $clock.AddDays($day)
    $data = New-PantheonRenderData 'sample' $then
    ($data.seats | Where-Object name -eq 'Atlas').lastRead = ConvertTo-Unix $then.AddHours(-2)
    ($data.seats | Where-Object id -eq 'row-1').reset = ConvertTo-Unix $then
    $script:UI.Rows.Children.Clear(); $script:UI.HeroLines.Children.Clear(); $script:UI.PaceLines.Children.Clear()
    Update-PantheonView $data $theme @{} $then
    $rootPanel.Measure([Windows.Size]::new(1564, [double]::PositiveInfinity))
    $rootPanel.Arrange([Windows.Rect]::new($rootPanel.DesiredSize))
    $rootPanel.UpdateLayout()
    $viewer = $script:UI.PantheonScroll
    if ($viewer.ExtentHeight -gt $viewer.ViewportHeight + 0.5) {
        "$($then.ToLocalTime().DayOfWeek) $([Math]::Round($viewer.ExtentHeight, 1)) of $([Math]::Round($viewer.ViewportHeight, 1))" }
})
Check 'the overview fits the laptop card without a scroll bar on each day of the week' ($tooTall.Count -eq 0) ($tooTall -join ', ')
# HW redesign (#457): the level ramp. A share is green up to 50%, amber above 50%, orange above 75% and red only at
# 100%, when the limit is reached; the score is green from 80, amber from 50, neutral below; the pace word is amber
# when fast or close. Every text colour reads at WCAG AA on both cards.
Check 'shares: green up to 50%, amber above 50%, orange above 75%, red only at 100%' (
    (@(0, 50, 50.1, 75, 75.1, 99.6, 100, $null) | ForEach-Object { Get-PantheonLevel $_ }) -join ' ' -eq 'green green amber amber orange orange red gray') ''
$darkFrame = Get-PantheonFrame 'dark'
Check 'a 0% share and a missing one are muted; the score follows its 80/50 bands, never red' (
    (New-PantheonPercent 0 $theme 16).Foreground -eq $darkFrame.sub -and (New-PantheonPercent $null $theme 16).Foreground -eq $darkFrame.sub -and
    (New-PantheonPercent 38 $theme 16).Foreground -eq $darkFrame.green -and (New-PantheonPercent 100 $theme 16).Foreground -eq $darkFrame.red -and
    (@(12, 50, 79, 80, 94) | ForEach-Object { $b = (New-PantheonScore ([pscustomobject]@{score=$_; band='red'}) $theme).Foreground
        if ($b -eq $darkFrame.green) { 'green' } elseif ($b -eq $darkFrame.amber) { 'amber' } elseif ($b -eq $darkFrame.fg) { 'neutral' } else { 'other' } }) -join ' ' -eq 'neutral amber amber green green' -and
    (New-PantheonScore $null $theme).Foreground -eq $darkFrame.sub) ''
$savedCulture = [Threading.Thread]::CurrentThread.CurrentCulture
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('tr-TR')
$recentKnown = New-PantheonRecentUse 12.44 '' '6 hours' $theme
$recentWhole = New-PantheonRecentUse 30 '' '24 hours' $theme 16 $true
$recent99 = New-PantheonRecentUse 99.376 '' '24 hours' $theme 16 $false
$recentWhole99 = New-PantheonRecentUse 99 '' '24 hours' $theme 16 $true
[Threading.Thread]::CurrentThread.CurrentCulture = $savedCulture
$recentZero = New-PantheonRecentUse 0 '' '6 hours' $theme
$recentUnknown = New-PantheonRecentUse $null 'No reading within 30 min of 24 h ago, so the use over 24 h is unknown.' '24 hours' $theme
$recentBare = New-PantheonRecentUse $null '' '6 hours' $theme
$recentWhole99Text = (@($recentWhole99.Inlines | ForEach-Object { $_.Text }) -join '')
Check 'recent use shows whole numbers outside [99, 100), truncated 2 decimals in [99, 100) with invariant dot, and ≈ only at whole 99' (
    $recentKnown.Text -eq '12%' -and $recentWhole.Text -eq '30%' -and $recentWhole.ToolTip -eq '30% of the weekly limit used in the last 24 hours' -and
    $recent99.Text -eq '99.37%' -and $recentWhole99Text -eq ('99.00%' + [char]0x2009 + [char]0x2248) -and
    $recentWhole99.ToolTip -like '*source reports whole percent*' -and $recentKnown.Foreground -eq $darkFrame.fg -and
    $recentKnown.FontWeight -eq [Windows.FontWeights]::Bold -and $recentKnown.FontSize -eq 16 -and
    $recentKnown.ToolTip -eq '12% of the weekly limit used in the last 6 hours') "$($recentKnown.Text) / $($recent99.Text) / $recentWhole99Text"
Check 'recent use: a 0% is muted, an unknown span is a muted reason, never a 0' (
    $recentZero.Text -eq '0%' -and $recentZero.Foreground -eq $darkFrame.sub -and
    $recentUnknown.Text -eq 'No history' -and $recentUnknown.Foreground -eq $darkFrame.sub -and $recentUnknown.ToolTip -like 'No reading within 30 min*' -and
    $recentBare.Text -eq 'No history' -and $recentBare.ToolTip -eq 'The use over the last 6 hours is unknown.') "$($recentZero.Text) / $($recentUnknown.ToolTip)"
$unknownReset = New-PantheonReset ([pscustomobject]@{ reset = $null }) $theme (ConvertTo-Unix $clock)
$knownReset = New-PantheonReset ([pscustomobject]@{ reset = (ConvertTo-Unix $clock) + 3600 }) $theme (ConvertTo-Unix $clock)
Check 'an unknown weekly reset is labelled Waiting; a known one is neutral text, never a level colour' (
    $unknownReset.Text -eq 'Waiting' -and $unknownReset.Foreground -eq $darkFrame.sub -and
    $knownReset.Foreground -eq $darkFrame.fg -and $knownReset.Text -eq (Format-PantheonTime ((ConvertTo-Unix $clock) + 3600) 'ddd HH:mm')) "$($unknownReset.Text) / $($knownReset.Text)"
Check 'pace words: amber when fast or close, red only at the limit, else muted' (
    (Get-PantheonPaceBrush @{status='Too fast'; level='red'} $theme) -eq $darkFrame.amber -and
    (Get-PantheonPaceBrush @{status='Cutting close'; level='amber'} $theme) -eq $darkFrame.amber -and
    (Get-PantheonPaceBrush @{status='Limit reached'; level='red'} $theme) -eq $darkFrame.red -and
    (Get-PantheonPaceBrush @{status='On pace'; level='green'} $theme) -eq $darkFrame.sub) ''
$hueOf = { param([string]$Hex)
    $v = [Convert]::ToInt32($Hex.TrimStart('#').Substring($Hex.TrimStart('#').Length - 6), 16)
    $r = (($v -shr 16) -band 255) / 255.0; $g = (($v -shr 8) -band 255) / 255.0; $b = ($v -band 255) / 255.0
    $max = [Math]::Max($r, [Math]::Max($g, $b)); $min = [Math]::Min($r, [Math]::Min($g, $b)); $d = $max - $min
    $h = if ($d -eq 0) { 0 } elseif ($max -eq $r) { 60 * ((($g - $b) / $d) % 6) } elseif ($max -eq $g) { 60 * (($b - $r) / $d + 2) } else { 60 * (($r - $g) / $d + 4) }
    if ($h -lt 0) { $h += 360 }
    @{ hue = $h; sat = $(if ($max -eq 0) { 0 } else { $d / $max }) } }
# Never pink or magenta: no saturated hue from 280 to 345 degrees in the account hues, the rim or the ramp.
$pink = @($script:PantheonHues + $script:PantheonRim | Where-Object { $c = & $hueOf $_; $c.sat -ge 0.25 -and $c.hue -ge 280 -and $c.hue -le 345 })
Check 'account hues and the rim are HW colours, 8 distinct, never pink or magenta' (
    $pink.Count -eq 0 -and @($script:PantheonHues | Sort-Object -Unique).Count -eq 8 -and
    $script:PantheonHues[0..5] -notcontains '#FBBF24' -and $script:PantheonHues[0..5] -notcontains '#FB923C') ($pink -join ',')
$script:PantheonFrame = $null
$lightFrame = Get-PantheonFrame 'light'
$lightTheme = @{ name = 'light' }
Check 'the light theme keeps the ramp in its deeper shades: green, amber, orange, red at 100%' (
    (@(20, 60, 87, 100) | ForEach-Object { [string](Get-PantheonLevelBrush (Get-PantheonLevel $_) $lightTheme) }) -join ' ' -eq '#FF047857 #FF8A5A00 #FFB34D00 #FFB91C1C' -and
    (Get-PantheonLevelBrush 'orange' $lightTheme) -eq $lightFrame.orange) ''
# Red means a reached limit only: the orange of a nearly full share keeps clear of red's hue in both themes.
$nearRed = foreach ($name in 'dark', 'light') { $script:PantheonFrame = $null; $c = & $hueOf ([string](Get-PantheonFrame $name).orange); if ($c.hue -lt 22 -or $c.hue -gt 34) { "$name $([Math]::Round($c.hue))" } }
Check 'the orange step stays orange (22-34 degrees), never red-looking, in both themes' (@($nearRed).Count -eq 0) (@($nearRed) -join ', ')
$contrast = foreach ($pair in @(@('dark', '#26263B', '#15151F', '#2A2A40', '#18182A'), @('light', '#FFFFFF', '#F3F5FB', '#FFFFFF', '#EEF1F8'))) {
    $script:PantheonFrame = $null
    $f = Get-PantheonFrame $pair[0]
    foreach ($role in 'sub', 'fg', 'green', 'amber', 'orange', 'red') {
        foreach ($bg in $pair[1..4]) { [pscustomobject]@{ name = "$($pair[0]) $role on $bg"; ratio = (Get-ContrastRatio ('#' + ([string]$f[$role]).Substring(3)) $bg) } }
    }
    # The pill labels: each account hue as text (darkened by half on the light theme) on the pill.
    foreach ($hue in $script:PantheonHues) {
        foreach ($bg in $pair[3..4]) { [pscustomobject]@{ name = "$($pair[0]) label $hue on $bg"; ratio = (Get-ContrastRatio ('#' + ([string]$f.hues[$hue].text).Substring(3)) $bg) } }
    }
}
$mismatch = foreach ($name in 'dark', 'light') {
    $script:PantheonFrame = $null
    $f = Get-PantheonFrame $name
    foreach ($hue in $script:PantheonHues) {
        $d = & $hueOf ([string]$f.hues[$hue].dot); $l = & $hueOf ([string]$f.hues[$hue].text)
        if ([Math]::Abs($d.hue - $l.hue) -gt 3 -or [Math]::Abs($d.sat - $l.sat) -gt 0.05) { "$name $hue" }
    }
}
Check 'each seat dot has the same hue as its pill label (the light label only darker), in both themes' (@($mismatch).Count -eq 0) (@($mismatch) -join ', ')
$script:PantheonFrame = $null
Check 'muted, neutral, ramp and pill label text reach WCAG AA on the card and the pill in both themes' (
    @($contrast | Where-Object { $_.ratio -lt 4.5 }).Count -eq 0) ((@($contrast | Where-Object { $_.ratio -lt 4.5 }) | ForEach-Object { "$($_.name) $([Math]::Round($_.ratio, 2))" }) -join ', ')
# QA-01: a refused Olympus token offers to add a current one in the card, as a refused score token does.
$refusedData = New-PantheonRenderData 'sample' $clock
$refusedData.status = 'unauthorized'; $refusedData.message = 'Olympus refused the token.'
Update-PantheonView $refusedData $theme @{} $clock
$tokenActions = @($script:UI.PantheonHeader.Children | Where-Object { $_ -is [Windows.Controls.WrapPanel] } |
    ForEach-Object { $_.Children } | Where-Object { $_ -is [Windows.Controls.Button] -and $_.Content.Text -eq 'Add Olympus token' })
Check 'TC-434 a refused Olympus token shows an Add Olympus token action in the card' ($tokenActions.Count -eq 1) $tokenActions.Count
# A roster of 1 seat counts it in the singular, also when an Antigravity seat shows its 2 pool limits.
$chips = foreach ($names in @('Atlas'), @('Hyperion · Gemini', 'Hyperion · Claude and GPT')) {
    $oneSeat = New-PantheonRenderData 'pools' $clock
    $oneSeat.seats = @($oneSeat.seats | Where-Object { $_.name -in $names })
    Update-PantheonView $oneSeat $theme @{} $clock
    $script:UI.PlanText.Text
}
Check 'TC-468 the seat chip says 1 seat, not 1 seats' (($chips -join ' / ') -eq '1 seat / 1 seat · 2 limits') ($chips -join ' / ')
# A loss that rounds to 0.0 points reads "Full points", like any smaller loss; it never reads "−0 pts".
$lost = @(0.04, 0.05, 0.06) | ForEach-Object { Format-PantheonLost $_ }
Check 'TC-470 a score part never reads minus 0 pts' (($lost -join ' / ') -eq 'Full points / Full points / −0.1 pts') ($lost -join ' / ')
# Extended detail view for Claude without Fable shows Not available (never 0%), and non-Claude keeps Weekly limit.
Set-CardLayout (Get-CardLayout 1536 960 1536 872)
$lyraData = New-PantheonRenderData 'sample' $clock
$script:PantheonSelected = 'row-5'
$script:UI.Rows.Children.Clear(); $script:UI.HeroLines.Children.Clear(); $script:UI.PaceLines.Children.Clear()
Update-PantheonView $lyraData $theme @{} $clock
$lyraTitles = @($script:UI.Rows.Children | ForEach-Object { $_.Children[0].Children[1].Text })
$lyraFableChip = $script:UI.Rows.Children[1].Children[0].Children[0].Child.Text
Check 'Claude detail without Fable shows Week · all models and Week · Fable Not available (never 0%)' (
    $lyraTitles[0] -eq 'Week · all models' -and $lyraTitles[1] -eq 'Week · Fable' -and $lyraFableChip -eq 'Not available') "$($lyraTitles -join ',') / $lyraFableChip"

$polarisData = New-PantheonRenderData 'sample' $clock
$script:PantheonSelected = 'row-6'
$script:UI.Rows.Children.Clear(); $script:UI.HeroLines.Children.Clear(); $script:UI.PaceLines.Children.Clear()
Update-PantheonView $polarisData $theme @{} $clock
$polarisTitles = @($script:UI.Rows.Children | ForEach-Object { $_.Children[0].Children[1].Text })
Check 'non-Claude seat detail keeps Weekly limit without Week · Fable' (
    $polarisTitles[0] -eq 'Weekly limit' -and ($polarisTitles -notcontains 'Week · Fable')) ($polarisTitles -join ',')
# Extended detail view shows the checked staleCause in plain words when a seat is stale, never a bare Stale label.
$staleData = New-PantheonRenderData 'sample' $clock
$staleSeat = $staleData.seats | Where-Object id -eq 'row-6'
$staleSeat.stale = $true
$staleSeat.lastRead = ConvertTo-Unix $clock.AddHours(-2)
$staleSeat | Add-Member -NotePropertyName staleCause -NotePropertyValue 'sign-in expired on Workstation A' -Force
$script:PantheonSelected = 'row-6'
$script:UI.Rows.Children.Clear(); $script:UI.HeroLines.Children.Clear(); $script:UI.PaceLines.Children.Clear()
Update-PantheonView $staleData $theme @{} $clock
$staleCauseNode = [Windows.LogicalTreeHelper]::FindLogicalNode($script:UI.HeroLines, 'StaleCause')
Check 'stale seat extended detail displays the checked staleCause in plain words' (
    $null -ne $staleCauseNode -and $staleCauseNode.Text -eq 'sign-in expired on Workstation A') "$($staleCauseNode.Text)"

# Kronos on 2026-12-20: its last Grok reading came before its week reset and no host sent a newer one. The row stays in
# the overview and says since when and why; the seat detail still lists its weekly limit with the same words.
$nowUnix = ConvertTo-Unix $clock
Set-CardLayout (Get-CardLayout 1536 960 1536 872)
$kronosStale ={ param($Weekly, $Reset, [string]$Cause)
    $d = New-PantheonRenderData 'sample' $clock
    $k = $d.seats | Where-Object name -eq 'Kronos'
    $k.weekly = $Weekly; $k.reset = $Reset; $k.stale = $true; $k.lastRead = $nowUnix - 26 * 3600
    $k.last6h = $null; $k.last24h = $null; $k.pace2h = $null; $k.pace24h = $null
    $k | Add-Member -NotePropertyName staleCause -NotePropertyValue $Cause -Force
    return $d
}
$kronosRowText = { param($Data)
    $script:PantheonSelected = $null
    $script:UI.Rows.Children.Clear(); $script:UI.HeroLines.Children.Clear(); $script:UI.PaceLines.Children.Clear()
    Update-PantheonView $Data $theme @{} $clock
    $row = @($script:UI.PantheonScroll.Content.Children | Where-Object { $_ -is [Windows.Controls.Button] } |
        Where-Object { [Windows.LogicalTreeHelper]::FindLogicalNode($_.Content, 'Account').Text -eq 'Kronos' })
    if ($row.Count -ne 1) { return $null }
    $detail = [Windows.LogicalTreeHelper]::FindLogicalNode($row[0].Content, 'Detail')
    $script:kronosRowTip = [string]$detail.ToolTip
    return ((@($detail.Inlines) | ForEach-Object { $_.Text }) -join '').Replace([string][char]0x00A0, ' ')
}
$since = Format-PantheonTime ($nowUnix - 26 * 3600) 'ddd HH:mm'
$resetAt = $nowUnix - 25 * 3600
$olympusCause = 'no fresh reading from Chariot since Dec 19 18:27; no fresh reading from Ancile since Dec 19 18:16'
$endedText = & $kronosRowText (& $kronosStale 100.0 $resetAt $olympusCause)
Check 'a stale Kronos row whose week reset since stays in the overview with the reset and the cause' (
    $endedText -eq "no fresh reading since $since · week reset $(Format-PantheonTime $resetAt 'ddd HH:mm')" -and
    $script:kronosRowTip -eq "no fresh reading since $since · week reset $(Format-PantheonTime $resetAt 'ddd HH:mm') · $olympusCause") "$endedText / $script:kronosRowTip"
$oldShareText = & $kronosRowText (& $kronosStale 34.0 ($nowUnix + 86400) 'reader failed on Ares')
Check 'a stale Grok-shaped reading with an old share says no fresh reading since its time and why' (
    $oldShareText -eq "no fresh reading since $since · reader failed on Ares") "$oldShareText"
$unreadText = & $kronosRowText (& $kronosStale $null $null 'service timed out on Helios')
Check 'an unreadable Kronos reading with no share keeps its row with its cause' (
    $unreadText -eq "no fresh reading since $since · service timed out on Helios") "$unreadText"
$kronosDetailData = & $kronosStale 100.0 $resetAt $olympusCause
$script:PantheonSelected = ($kronosDetailData.seats | Where-Object name -eq 'Kronos').id
$script:UI.Rows.Children.Clear(); $script:UI.HeroLines.Children.Clear(); $script:UI.PaceLines.Children.Clear()
Update-PantheonView $kronosDetailData $theme @{} $clock
$kronosLimit = @($script:UI.Rows.Children | Where-Object Name -eq 'UnavailableLimitRow')
$kronosLimitTexts = if ($kronosLimit.Count) { @([Windows.LogicalTreeHelper]::GetChildren($kronosLimit[0]) | ForEach-Object { @($_.Children | ForEach-Object { if ($_ -is [Windows.Controls.TextBlock]) { $_.Text } }) }) } else { @() }
Check 'the Kronos detail without a current week lists its weekly limit with since when and why' (
    $kronosLimit.Count -eq 1 -and $kronosLimitTexts -contains 'Weekly limit' -and
    ($kronosLimitTexts -join '|') -like "*no fresh reading since $since · week reset*$olympusCause*" -and $script:UI.LimitsHeader.Visibility -eq 'Visible') ($kronosLimitTexts -join '|')
$script:PantheonSelected = $null
. (Join-Path $PSScriptRoot 'test-pantheon-pill.ps1')
