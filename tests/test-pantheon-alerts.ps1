# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
# Runs within the Pantheon suite, with its Check function and widget folder $Dir.
& {
    $want = @('Get-PantheonAlerts', 'New-PantheonWindow', 'Test-PantheonFresh', 'Get-AlertsDue',
        'Test-Snoozed', 'Test-AlertSent', 'Get-Left', 'ConvertTo-UtcTime', 'ConvertTo-Unix',
        'Get-ResetText', 'Format-Span', 'Format-LocalTime', 'Format-UsedShare')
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
    Check 'each seat crossing a threshold at the same reset has its own alert' ($due.Count -eq 2 -and $due[0].title -like 'Alpha*75.42%*' -and $due[0].title -notlike '*≈*' -and $due[1].title -like 'Beta*94.00% ≈*' -and $due[1].text -like '*Source reports whole percent.*') ($due.title -join ', ')
    foreach ($alert in $due) { foreach ($key in $alert.keys) { $sent[$key] = $epoch } }
    Check 'the same readings do not alert twice' (@(Get-PantheonAlerts $data $settings $sent $now).Count -eq 0) ''
    $alpha.weekly = 90.25
    $due = @(Get-PantheonAlerts $data $settings $sent $now)
    Check 'a second threshold alerts only for the seat that just crossed it' ($due.Count -eq 1 -and $due[0].title -like 'Alpha*90.25%*') ($due.title -join ', ')
    $alpha.lastRead = $epoch - 1801
    $beta.stale = $true
    Check 'outdated and unreadable seats never send alerts' (@(Get-PantheonAlerts $data $settings @{} $now).Count -eq 0) ''
    $beta.stale = $false; $beta.reset += 604800
    Check 'a new weekly window can alert again' (@(Get-PantheonAlerts $data $settings $sent $now).Count -eq 1) ''
    $settings.snooze_until = $epoch + 60
    Check 'snoozing applies to all seats' (@(Get-PantheonAlerts $data $settings @{} $now).Count -eq 0) ''
}
