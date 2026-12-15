# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use

function Get-PantheonAlerts {
    param($Data, $Settings, $Sent, $Now = [DateTime]::UtcNow)
    if ($Data.status -ne 'ok' -or -not $Settings.alerts) { return }
    $nowUnix = ConvertTo-Unix $Now
    foreach ($seat in $Data.seats) {
        if (-not (Test-PantheonFresh $seat $nowUnix) -or -not $seat.id -or $seat.reset -le $nowUnix) { continue }

        # Get-AlertsDue already handles snooze, reset drift and jumps across multiple thresholds.
        # Give it just this seat/pool's entries (namespaced for Fable when Fable is the active limit).
        $isFable = ([string]$seat.activeLimit -eq 'fable')
        $prefix = [Uri]::EscapeDataString([string]$seat.id) + $(if ($isFable) { '/fable/' } else { '/' })
        $product = if ($isFable) { "$($seat.name) · Fable" } else { [string]$seat.name }
        $seatSent = @{}
        foreach ($key in $Sent.Keys) {
            if ($key.StartsWith($prefix, [StringComparison]::Ordinal)) {
                $seatSent[$key.Substring($prefix.Length)] = $Sent[$key]
            }
        }
        $reading = @{ weekly = New-PantheonWindow $seat.weekly $seat.reset 604800 ([bool]$seat.weeklyWhole) }
        foreach ($alert in (Get-AlertsDue $reading $null $Settings $seatSent $product $Now)) {
            $alert.keys = @($alert.keys | ForEach-Object { $prefix + $_ })
            $alert
        }
    }
}
