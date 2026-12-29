# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
# Runs within the Pantheon suite, with its Check function and widget folder $Dir.
& {
    $want = @('Get-PantheonAlerts', 'New-PantheonWindow', 'Test-PantheonFresh', 'Get-AlertsDue',
        'Test-Snoozed', 'Test-AlertSent', 'Get-Left', 'ConvertTo-UtcTime', 'ConvertTo-Unix',
        'Get-ResetText', 'Format-Span', 'Format-LocalTime', 'Test-QuotaPercentDecimal', 'Format-QuotaPercent', 'Format-UsedShare')
    foreach ($file in 'pantheon-widget.ps1', 'pantheon-view.ps1', 'pantheon-alerts.ps1') {
        $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Dir $file), [ref]$null, [ref]$null)
        foreach ($fn in $ast.FindAll({ param($node)
            $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $want -contains $node.Name
        }, $true)) { . ([scriptblock]::Create($fn.Extent.Text)) }
    }
    $now = [DateTime]::UtcNow
    $epoch = [long](ConvertTo-Unix $now)
    $settings = @{ alerts = $true; alert_at = @(25, 10); snooze_until = 0 }
    $alpha = @{ id = 'a'; name = 'Alpha'; weekly = 75.42; weeklyWhole = $false; lastRead = $epoch; reset = $epoch + 172800; stale = $false }
    $beta = $alpha.Clone(); $beta.id = 'b/pool'; $beta.name = 'Beta'; $beta.weekly = 94; $beta.weeklyWhole = $true
    $data = @{ status = 'ok'; seats = @($alpha, $beta) }
    $sent = @{}
    $due = @(Get-PantheonAlerts $data $settings $sent $now)
    Check 'each seat crossing a threshold at the same reset has its own alert without ≈ below 99' ($due.Count -eq 2 -and $due[0].title -like 'Alpha*75%*' -and $due[0].title -notlike '*≈*' -and $due[1].title -like 'Beta*94%*' -and $due[1].title -notlike '*≈*' -and $due[1].text -notlike '*Source reports whole percent.*') ($due.title -join ', ')
    foreach ($alert in $due) { foreach ($key in $alert.keys) { $sent[$key] = $epoch } }
    Check 'the same readings do not alert twice' (@(Get-PantheonAlerts $data $settings $sent $now).Count -eq 0) ''
    $alpha.weekly = 99.376
    $due = @(Get-PantheonAlerts $data $settings $sent $now)
    Check 'a second threshold in [99, 100) cuts to 2 decimals without ≈ for precise sources' ($due.Count -eq 1 -and $due[0].title -like 'Alpha*99.37%*' -and $due[0].title -notlike '*≈*') ($due.title -join ', ')
    $beta99 = $beta.Clone(); $beta99.weekly = 99; $beta99.weeklyWhole = $true
    $due99 = @(Get-PantheonAlerts @{ status = 'ok'; seats = @($beta99) } $settings @{} $now)
    Check 'a whole-percent seat at 99 keeps 99.00% ≈ and provenance note' ($due99.Count -eq 1 -and $due99[0].title -like 'Beta*99.00% ≈*' -and $due99[0].text -like '*Source reports whole percent.*') ($due99.title -join ', ')
    $alpha.lastRead = $epoch - 1801
    $beta.stale = $true
    Check 'outdated and unreadable seats never send alerts' (@(Get-PantheonAlerts $data $settings @{} $now).Count -eq 0) ''
    $skewed = $alpha.Clone(); $skewed.lastRead = $epoch + 30; $skewed.stale = $false
    $farFuture = $alpha.Clone(); $farFuture.lastRead = $epoch + 61; $farFuture.stale = $false
    Check 'a reading up to 60 s ahead of the local clock stays fresh and alerts, matching the collector, while >60 s stays stale' (
        (Test-PantheonFresh $skewed $epoch) -and -not (Test-PantheonFresh $farFuture $epoch) -and
        @(Get-PantheonAlerts @{ status = 'ok'; seats = @($skewed, $farFuture) } $settings @{} $now).Count -eq 1) (
        "skew30=$(Test-PantheonFresh $skewed $epoch), skew61=$(Test-PantheonFresh $farFuture $epoch)")
    $beta.stale = $false; $beta.reset += 604800
    Check 'a new weekly window can alert again' (@(Get-PantheonAlerts $data $settings $sent $now).Count -eq 1) ''
    $settings.snooze_until = $epoch + 60
    Check 'snoozing applies to all seats' (@(Get-PantheonAlerts $data $settings @{} $now).Count -eq 0) ''
    $settings.snooze_until = 0
    $fableSeat = @{ id = 'sol'; name = 'Sol'; activeLimit = 'fable'; weekly = 82.4; weeklyWhole = $false; lastRead = $epoch; reset = $epoch + 172800; stale = $false }
    $fableDue = @(Get-PantheonAlerts @{ status = 'ok'; seats = @($fableSeat) } $settings @{} $now)
    Check 'a Claude seat driven by Fable alerts with Fable label and namespaced key' (
        $fableDue.Count -eq 1 -and $fableDue[0].title -like 'Sol · Fable*82%*' -and $fableDue[0].keys[0] -like 'sol/fable/*') ($fableDue.title -join ', ')
}
