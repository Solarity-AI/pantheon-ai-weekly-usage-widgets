# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
# Loaded by the offscreen Pantheon view tests with the real pill XAML, brushes and shared helpers.
& {
    $time = [DateTimeOffset]::FromUnixTimeSeconds(1900000000)
    $epoch = $time.ToUnixTimeSeconds()
    $rows = @(
        @{seatId='atlas'; name='Atlas'; weekly=0; weeklyWhole=$false; fiveHour=99; lastRead=$epoch},
        @{seatId='atmos'; name='Atmos'; weekly=84.25; weeklyWhole=$false; lastRead=$epoch},
        @{seatId='zeta'; name='Artemis'; weekly=84.25; weeklyWhole=$true; lastRead=$epoch},
        @{seatId='dual'; name='Hyperion · Gemini'; weekly=19.42; weeklyWhole=$false; lastRead=$epoch},
        @{seatId='dual'; name='Hyperion · Claude and GPT'; weekly=93.15; weeklyWhole=$false; lastRead=$epoch},
        @{seatId='empty'; name='Elm'; weekly=$null; fiveHour=100},
        @{seatId='expired'; name='Old'; weekly=80; reset=$epoch; lastRead=$epoch},
        @{seatId='older'; name='Orion'; weekly=58.6; weeklyWhole=$false; stale=$true; lastRead=$epoch-7200})
    foreach ($compact in $false,$true) {
        $script:Settings = @{compact=$compact}
        $pv = New-PillVisual
        $script:Pills = @($pv)
        Set-PantheonPillState @{} $rows $theme @{status='ok'} $time.UtcDateTime
        $metrics = $script:PillState.metrics
        $labels = $metrics.label -join ' '
        Check "weekly usage descends, name breaks ties, unknowns come last, compact=$compact" ($labels -eq 'HYPERION ARTEMIS ATMOS ORION ATLAS ELM OLD') $labels
        $text = $metrics.value -join ' '
        Check "weekly-only pill shows whole percents below 99, keeps zero, marks old data, compact=$compact" ($text -eq 'G 19% C 93% 84% 84% 59%* 0% — —') $text
        $colors = $metrics.level -join ' '
        Check "pill shares in the level ramp: orange from 75%, amber from 50%, green below, red only at 100%, compact=$compact" ($colors -eq 'orange orange orange amber green gray gray') $colors
        $desc = [Windows.Automation.AutomationProperties]::GetName($pv.UI.Pill)
        Check "accessible pill and tooltip give full names, both pools and reading age without whole-percent note below 99, compact=$compact" (
            $desc -like '*Hyperion · Gemini 19% weekly · Hyperion · Claude and GPT 93% weekly*Artemis 84% weekly*Orion 59% weekly, last read 2h 0m ago*' -and
            $desc -notlike '*source reports whole percent*' -and $desc -notlike '*99.00%*' -and $pv.UI.Pill.ToolTip -eq $desc) $desc
        $cells = @($pv.UI.PillContent.Children | Where-Object { $_ -is [Windows.Controls.Border] })
        $hairlines = @($pv.UI.PillContent.Children | Where-Object { $_ -is [Windows.Shapes.Rectangle] })
        $part = { param($Cell, [string]$Name) [Windows.LogicalTreeHelper]::FindLogicalNode($Cell, $Name) }
        # Each share's value and bar: 1 per cell, or 1 per pool column in an Antigravity seat's cell.
        $shares = { param($Cell) $pools = & $part $Cell 'Pools'; if ($pools) { @($pools.Children) } else { @($Cell.Child) } }
        $valueOf = { param($Box) $tb = & $part $Box 'Value'
            $shown = if ($tb.Inlines.Count -gt 1) { @($tb.Inlines | ForEach-Object { $_.Text }) -join '' } else { $tb.Text }
            $shown -replace [char]0x2009, ' ' }
        $actualText = @($cells | ForEach-Object { @(& $shares $_ | ForEach-Object { & $valueOf $_ }) -join ' ' }) -join ' '
        Check "visible pill cells render whole weekly values below 99 without ≈ and with level brush, compact=$compact" (
            $actualText -eq 'G 19% C 93% 84% 84% 59%* 0% — —' -and
            $cells[1].ToolTip -notlike '*source reports whole percent*' -and
            (& $part $cells[1] 'Value').Foreground -eq (Get-PantheonFrame $theme.name).orange -and
            (& $part $cells[3] 'Value').Foreground -eq (Get-PantheonFrame $theme.name).amber) $actualText
        # Regression: an Antigravity seat's 2 quota pools (Gemini, Claude and GPT) both show in its 1 cell, under its
        # name, as 2 side-by-side columns with a short pool tag, each share in its own level colour; the pill used to
        # show only the higher pool.
        $poolBoxes = @(& $shares $cells[0])
        $frameNow = Get-PantheonFrame $theme.name
        Check "an Antigravity seat's cell shows both quota pools side by side under 1 name, compact=$compact" (
            (& $part $cells[0] 'Label').Text -eq 'HYPERION' -and $poolBoxes.Count -eq 2 -and
            (& $valueOf $poolBoxes[0]) -eq 'G 19%' -and (& $valueOf $poolBoxes[1]) -eq 'C 93%' -and
            (& $part $poolBoxes[0] 'Value').Foreground -eq $frameNow.green -and (& $part $poolBoxes[1] 'Value').Foreground -eq $frameNow.orange -and
            @($metrics[0].pools.pool) -join ',' -eq 'Gemini,Claude and GPT') (@($poolBoxes | ForEach-Object { & $valueOf $_ }) -join ' / ')
        # Owner request (#505): a bar under each number, HW's pill meter, filled to the weekly share in the number's
        # colour; an old reading's fill is muted and no reading is the track alone.
        $pv.Win.Content.Measure([Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity))
        $pv.Win.Content.Arrange([Windows.Rect]::new($pv.Win.Content.DesiredSize))
        $pv.Win.Content.UpdateLayout()
        $badBars = @(for ($i = 0; $i -lt $cells.Count; $i++) {
          $boxes = @(& $shares $cells[$i])
          $parts = @(if (@($metrics[$i].pools | Where-Object { $_ }).Count) { $metrics[$i].pools } else { $metrics[$i] })
          for ($k = 0; $k -lt $boxes.Count; $k++) {
            $m = $parts[$k]; $bar = & $part $boxes[$k] 'Bar'; $fill = & $part $boxes[$k] 'Fill'; $value = & $part $boxes[$k] 'Value'
            # HW's bar: 2.6 DIP tall, inset 8 DIP from each side of its cell (a pool's bar: 8 DIP from the cell's outer
            # edge and from the other pool's bar).
            $left = $bar.TranslatePoint([Windows.Point]::new(0, 0), $cells[$i]).X
            $right = $cells[$i].ActualWidth - $left - $bar.ActualWidth
            $wantLeft = if ($k -eq 0) { $script:PantheonPillType.barInset } else { $null }
            $wantRight = if ($k -eq $boxes.Count - 1) { $script:PantheonPillType.barInset } else { $null }
            $why = @()
            if ($bar.Height -ne 2.6 -or $bar.ActualWidth -lt 20 -or ($null -ne $wantLeft -and [Math]::Abs($left - $wantLeft) -gt 1.25) -or
                ($null -ne $wantRight -and [Math]::Abs($right - $wantRight) -gt 1.25)) { $why += "bar at $left to $right, width $($bar.ActualWidth), height $($bar.Height)" }
            if ((& $part $boxes[$k] 'Track').CornerRadius.TopLeft -ne $bar.Height / 2) { $why += 'square ends' }
            if ($null -eq $m.weekly) { if ($fill) { $why += 'fill without a reading' } }
            else {
                $want = [Math]::Max($bar.Height, $bar.ActualWidth * [Math]::Min(100, $m.weekly) / 100)
                if ([Math]::Abs($fill.ActualWidth - $want) -gt 0.85) { $why += "fill $($fill.ActualWidth), want $want" }
                $end = if ($fill.Background -is [Windows.Media.LinearGradientBrush]) { $fill.Background.GradientStops[-1].Color } else { $fill.Background.Color }
                $wantColor = if ($m.stale) { (Get-PantheonFrame $theme.name).sub.Color } else { $value.Foreground.Color }
                if ($end -ne $wantColor) { $why += "colour $end, want $wantColor" }
            }
            if ($why) { "$($metrics[$i].label) $k`: $($why -join '; ')" } } })
        Check "each pill bar spans its cell, fills to the weekly share in the number's colour, muted when old, empty with no reading, compact=$compact" (
            $badBars.Count -eq 0 -and @($metrics | Where-Object stale).Count -eq 1 -and @($metrics | Where-Object { $null -eq $_.weekly }).Count -eq 2) ($badBars -join ' | ')
        $pillInner = 34 - 2 * $pv.UI.Pill.BorderThickness.Top
        $tall = @($cells | Where-Object { $_.Child.DesiredSize.Height -gt $pillInner })
        Check "label, number and bar fit inside the pill's rim, compact=$compact" ($tall.Count -eq 0) (@($cells | ForEach-Object { $_.Child.DesiredSize.Height }) -join ',')
        # HW's hairline (9.5 to 24.5 DIP of its 34) and cells: at least 44 DIP (38 compact), even side padding, and a
        # full name widens only its own cell, never cut.
        $minCell = if ($compact) { 38 } else { 44 }
        $cut = @($cells | Where-Object { ($_.ActualWidth - $_.Padding.Left - $_.Padding.Right) -lt (& $part $_ 'Label').DesiredSize.Width - 0.5 -or
            @(& $shares $_ | Where-Object { $_.ActualWidth -lt (& $part $_ 'Value').DesiredSize.Width - 0.5 }).Count })
        Check "a 1 DIP hairline 15 DIP tall sits between cells, HW-wide cells with even padding hold each full name, compact=$compact" (
            $hairlines.Count -eq $cells.Count - 1 -and @($hairlines | Where-Object { $_.Width -ne 1 -or $_.Height -ne 15 }).Count -eq 0 -and
            @($cells | Where-Object { $_.Padding.Left -ne $_.Padding.Right -or $_.Padding.Left -lt 4 -or $_.ActualWidth -lt $minCell }).Count -eq 0 -and
            $cut.Count -eq 0 -and $cells[0].ActualWidth -gt $cells[-1].ActualWidth -and $cells[0].ActualWidth -le 2.4 * $cells[1].ActualWidth) "$($hairlines.Count) hairlines, widths $(@($cells | ForEach-Object { [Math]::Round($_.ActualWidth, 1) }) -join ',')"
        $scoredRows = @($rows | ForEach-Object { $copy = @{} + $_; $copy.score = [pscustomobject]@{score=12; band='red'; parts=@()}; $copy })
        Set-PantheonPillState @{} $scoredRows $theme @{status='ok'; scoresStatus='ok'} $time.UtcDateTime
        $scoredMetrics = $script:PillState.metrics
        $scoredDesc = [Windows.Automation.AutomationProperties]::GetName($pv.UI.Pill)
        Check "the pill stays weekly-only when scores arrive, compact=$compact" (
            ($scoredMetrics.value -join ' ') -eq $text -and ($scoredMetrics.level -join ' ') -eq $colors -and
            ($scoredMetrics.label -join ' ') -eq $labels -and $scoredDesc -eq $desc) ($scoredMetrics.value -join ' ')
        $pv.UI.Pill.Measure([Windows.Size]::new([double]::PositiveInfinity,34))
        Check "pill expands to its measured cells, compact=$compact" ($pv.UI.Pill.DesiredSize.Width -ge $cells.Count * 36) $pv.UI.Pill.DesiredSize.Width
        Set-PantheonPillState @{} @() $theme @{status='no_token'} $time.UtcDateTime
        Check "token setup replaces the previous account cells, compact=$compact" (
            $pv.UI.PillContent.Children.Count -eq 1 -and $pv.UI.PillContent.Children[0].Text -eq 'Pantheon · Add token') $pv.UI.PillContent.Children[0].Text
        $pv.Win.Close()
    }
    # Pace risk (#464, kept with the HW ramp in #457): a seat whose overview pace word is amber shows its weekly share
    # at least in amber on the pill (a share the ramp already shows amber or orange keeps its colour); every other seat
    # keeps its ramp colour, an old reading never warns, and red stays for 100% only.
    $paceClock = [DateTime]::UtcNow
    $paceRows = @((New-PantheonRenderData 'sample' $paceClock).seats)
    $paceMetrics = @(Get-PantheonPillMetrics $paceRows $paceClock)
    $paceOf = @{}; foreach ($m in $paceMetrics) { $paceOf[$m.name] = $m }
    $risky = @($paceRows | Where-Object { Test-PantheonPaceRisk (Get-PantheonPace $_ $paceClock) } | ForEach-Object { $_.name })
    Check 'a seat marked Too fast on the overview is never green on the pill and says so' (
        $risky -contains 'Atlas' -and
        @($risky | Where-Object { $paceOf[$_].level -notin 'amber', 'orange' -or $paceOf[$_].description -notlike '*too fast*' }).Count -eq 0 -and
        @($paceMetrics | Where-Object { $_.name -notin $risky -and $_.level -ne (Get-PantheonLevel $_.weekly) }).Count -eq 0) (($paceMetrics | ForEach-Object { "$($_.name) $($_.level)" }) -join ', ')
    $lowFast = @($paceRows | Where-Object { $_.name -eq 'Atlas' } | ForEach-Object { $c = $_.PSObject.Copy(); $c.weekly = 20; $c })
    $lowFastMetric = & {
        function Get-PantheonPace { @{ status = 'Too fast'; level = 'red' } }
        @(Get-PantheonPillMetrics $lowFast $paceClock)[0]
    }
    Check 'a Too fast seat the ramp would show green turns amber on the pill' (
        $lowFastMetric.level -eq 'amber' -and $lowFastMetric.description -like '*too fast*') "$($lowFastMetric.level) $($lowFastMetric.description)"
    $staleRisk = @($paceRows | ForEach-Object { $c = $_.PSObject.Copy(); $c.lastRead = $c.lastRead - 7200; $c })
    Check 'an old reading never shows the pace cue on the pill' (
        @(Get-PantheonPillMetrics $staleRisk $paceClock | Where-Object { $_.level -ne (Get-PantheonLevel $_.weekly) -or $_.description -like '*too fast*' }).Count -eq 0) ''
    $atLimit = @($paceRows | ForEach-Object { $c = $_.PSObject.Copy(); if ($c.name -in $risky) { $c.weekly = 100 }; $c })
    Check 'a seat at its limit stays red on the pill, never amber' (
        @(Get-PantheonPillMetrics $atLimit $paceClock | Where-Object { $_.name -in $risky -and $_.level -ne 'red' }).Count -eq 0) ''
    [array]::Reverse($rows)
    $refreshed = @(Get-PantheonPillMetrics $rows $time.UtcDateTime)
    Check 'unchanged readings keep their order when collection order reverses' (($refreshed.label -join ' ') -eq $labels) ($refreshed.label -join ' ')
    $hueOf = @{}; foreach ($m in $refreshed) { $hueOf[$m.label] = $m.hue }
    Check 'each account label has an HW hue' (@($refreshed | Where-Object { $_.hue -notin $script:PantheonHues }).Count -eq 0) ($refreshed.hue -join ' ')
    ($rows | Where-Object { $_.seatId -eq 'atlas' }).weekly = 97
    $changed = @(Get-PantheonPillMetrics $rows $time.UtcDateTime)
    Check 'updated usage moves the account while keeping its full-name label' (($changed.label -join ' ') -eq 'ATLAS HYPERION ARTEMIS ATMOS ORION ELM OLD') ($changed.label -join ' ')
    # A name the registry repeats is numbered in seat ID order; a seat without a name falls back to its seat ID.
    $twins = @(@{seatId='b'; name='Vega'; weekly=10; lastRead=$epoch}, @{seatId='a'; name='Vega'; weekly=20; lastRead=$epoch},
        @{seatId='c-seat'; name=''; weekly=5; lastRead=$epoch})
    $twinLabels = @(Get-PantheonPillMetrics $twins $time.UtcDateTime).label -join ','
    Check 'a repeated seat name is numbered, a nameless seat shows its seat ID' ($twinLabels -eq 'VEGA,VEGA 2,C-SEAT') $twinLabels
    # Each pool keeps its own dash, old-reading mark and pace cue, and a seat's pools are numbered once, as 1 cell.
    $poolTwins = @(@{seatId='a'; name='Vega'; weekly=20; lastRead=$epoch},
        @{seatId='d'; name='Vega · Claude and GPT'; weekly=$null}, @{seatId='d'; name='Vega · Gemini'; weekly=2; lastRead=$epoch})
    $poolTwin = @(Get-PantheonPillMetrics $poolTwins $time.UtcDateTime)[1]
    Check 'a pool without a reading keeps its dash beside the other pool, under the seat''s numbered name' (
        $poolTwin.label -eq 'VEGA 2' -and $poolTwin.value -eq 'G 2% C —' -and @($poolTwin.pools).Count -eq 2 -and $null -eq @($poolTwin.pools)[1].weekly) "$($poolTwin.label) $($poolTwin.value)"
    $mixedRows = @(@{seatId='dual'; name='Hyperion · Gemini'; weekly=30; lastRead=$epoch},
        @{seatId='dual'; name='Hyperion · Claude and GPT'; weekly=40; lastRead=$epoch-7200})
    $mixed = & {
        function Get-PantheonPace($Seat) { if ($Seat.name -like '*Gemini') { @{ status = 'Too fast'; level = 'red' } } }
        @(Get-PantheonPillMetrics $mixedRows $time.UtcDateTime)[0]
    }
    Check 'each pool keeps its own pace cue and old-reading mark' (
        $mixed.value -eq 'G 30% C 40%*' -and @($mixed.pools).Count -eq 2 -and @($mixed.pools)[0].level -eq 'amber' -and
        @($mixed.pools)[1].level -eq 'green' -and -not @($mixed.pools)[0].stale -and @($mixed.pools)[1].stale -and $mixed.description -like '*Gemini 30% weekly, too fast*Claude and GPT 40% weekly, last read*') "$($mixed.value) $($mixed.pools.level -join ',')"
    # 99% band on the pill: 99.376 -> 99.37% (no ≈), whole-percent 99 -> 99.00% ≈, 98.6 -> 98% (no ≈), 100 -> 100% (no ≈).
    $bandRows = @(
        @{seatId='full'; name='Full'; weekly=100; weeklyWhole=$true; lastRead=$epoch},
        @{seatId='prec'; name='Precise'; weekly=99.376; weeklyWhole=$false; lastRead=$epoch},
        @{seatId='wh99'; name='Whole99'; weekly=99; weeklyWhole=$true; lastRead=$epoch},
        @{seatId='near'; name='Near'; weekly=98.6; weeklyWhole=$false; lastRead=$epoch})
    $bandMetrics = @(Get-PantheonPillMetrics $bandRows $time.UtcDateTime)
    Check 'pill shows 2 truncated decimals only in [99, 100) and ≈ only for whole-percent 99' (
        ($bandMetrics.value -join ' ') -eq '100% 99.37% 99.00% 98%' -and
        -not $bandMetrics[0].whole -and -not $bandMetrics[1].whole -and $bandMetrics[2].whole -and -not $bandMetrics[3].whole -and
        $bandMetrics[2].description -like '*99.00% weekly, source reports whole percent*') ($bandMetrics.value -join ' ')
    Check 'updated usage keeps each account''s hue' (@($changed | Where-Object { $hueOf[$_.label] -ne $_.hue }).Count -eq 0) ($changed.hue -join ' ')
    $pv = New-PillVisual; $script:Pills = @($pv); $script:Settings = @{compact=$false}
    Set-PantheonPillState @{} $rows $theme @{status='ok'} $time.UtcDateTime
    $firstCell = $pv.UI.PillContent.Children[0]
    $label = [Windows.LogicalTreeHelper]::FindLogicalNode($firstCell, 'Label')
    $share = [Windows.LogicalTreeHelper]::FindLogicalNode($firstCell, 'Value')
    $bar = [Windows.LogicalTreeHelper]::FindLogicalNode($firstCell, 'Bar')
    # HW's type (system-stats-widget Render.cs): a bold 8.6 DIP caps label in the account's hue over a bold 13 DIP
    # share in its level colour, over the bar; the 3 lines fit the 31 DIP inside the 34 DIP pill's 1.5 DIP rim, centred.
    $frame = Get-PantheonFrame $theme.name
    Check 'pill cells use HW''s type: a bold 13 DIP weekly share under a bold 8.6 DIP label in the account hue, over the bar' (
        $share.FontSize -eq 13 -and $share.FontWeight -eq [Windows.FontWeights]::Bold -and
        $label.FontSize -eq 8.6 -and $label.FontWeight -eq [Windows.FontWeights]::Bold -and
        $label.Foreground -eq $frame.hues[$script:PillState.metrics[0].hue].text -and
        $label.LineHeight + $share.Margin.Top + $share.LineHeight + $bar.Margin.Top + $bar.Height -le 31 -and $firstCell.Child.VerticalAlignment -eq 'Center') "$($share.FontSize) $($label.FontSize)"
    $rimStops = @($pv.UI.Pill.BorderBrush.GradientStops | ForEach-Object { ([string]$_.Color).Substring(3) })
    Check 'the pill wears HW''s 1.5 DIP rainbow rim, cyan to orange' (
        $pv.UI.Pill.BorderBrush -is [Windows.Media.LinearGradientBrush] -and $pv.UI.Pill.BorderThickness.Left -eq 1.5 -and
        $rimStops[0] -eq '22D3EE' -and $rimStops[-1] -eq 'FB923C') ($rimStops -join ',')
    # Fable tag on the taskbar pill when Fable is more used than all models; omitted when all models leads.
    $fablePillRows = @(
        @{seatId='sol'; name='Sol'; activeLimit='fable'; weekly=6.7; weeklyWhole=$false; lastRead=$epoch},
        @{seatId='zeus'; name='Zeus'; activeLimit='all'; weekly=59.6; weeklyWhole=$false; lastRead=$epoch})
    Set-PantheonPillState @{} $fablePillRows $theme @{status='ok'} $time.UtcDateTime
    $fableCells = @($pv.UI.PillContent.Children | Where-Object { $_ -is [Windows.Controls.Border] })
    $solVal = & $valueOf $fableCells[1].Child
    $zeusVal = & $valueOf $fableCells[0].Child
    Check 'pill shows Fable tag beside percentage when Fable leads and omits it when all models leads' (
        $solVal -eq 'Fable 7%' -and $zeusVal -eq '60%' -and
        $script:PillState.metrics[1].description -like 'Sol · Fable 7% weekly*' -and
        $script:PillState.metrics[0].description -notlike '*Fable*') "$solVal / $zeusVal"
    $pv.Win.Close()
    $script:Pills = @()
}
