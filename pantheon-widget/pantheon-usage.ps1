# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
# Emits one JSON snapshot. Quotas come only from Olympus, and the registry from Company Dashboard.
param([switch]$Force)

# Windows PowerShell 5.1 defaults to TLS 1.0 unless TLS 1.2 is opted in before HTTPS calls.
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { $null = $_ }

. (Join-Path $PSScriptRoot 'pantheon-credentials.ps1')

function ConvertTo-PantheonTimestamp($Value) {
    if ($null -eq $Value) { return $null }
    $date = [DateTimeOffset]::MinValue
    if ([DateTimeOffset]::TryParse([string]$Value, [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$date)) { return $date.ToUnixTimeSeconds() }
    # Windows PowerShell 5.1 writes an empty function result as {} inside an object.
    return $null
}

function Get-PantheonPercent($Value) {
    if ($null -eq $Value -or $Value -is [bool] -or $Value -is [string]) { return $null }
    if ($Value -isnot [ValueType] -or $Value -lt 0 -or $Value -gt 100) { return $null }
    return [Math]::Round([double]$Value, 2)
}

# The points of a weekly limit used in a recent span, as Olympus sends them (2 decimals); $null when Olympus has none.
function Get-PantheonRecentUse($Value) {
    if ($null -eq $Value -or $Value -is [bool] -or $Value -is [string] -or $Value -isnot [ValueType] -or $Value -lt 0) { return $null }
    return [Math]::Round([double]$Value, 2)
}

# True when the upstream source only reports whole-percent integers (never invent fractional precision).
function Get-PantheonWholePercent($Window, [string]$Tool, $Used) {
    if ($null -eq $Used) { return $false }
    if ($null -ne $Window) {
        $prop = $Window.PSObject.Properties['wholePercent']
        if ($prop -and $prop.Value -is [bool]) { return [bool]$prop.Value }
        $prop2 = $Window.PSObject.Properties['whole_percent']
        if ($prop2 -and $prop2.Value -is [bool]) { return [bool]$prop2.Value }
    }
    if ($Tool -eq 'antigravity') { return $false }
    return ([double]$Used -eq [Math]::Truncate([double]$Used))
}

# Keep fractional points per hour until display. A missing, negative or invalid rate is not zero use.
function Get-PantheonRate($Value) {
    if (-not (Test-PantheonNumber $Value) -or $Value -lt 0 -or
        [double]::IsNaN($Value) -or [double]::IsInfinity($Value)) { return $null }
    return [double]$Value
}

# Only numeric, whole cents or seconds enter the saved snapshot. Keep a missing amount distinct from a real zero.
function Get-PantheonInteger($Value, [long]$Minimum = 0) {
    if ((Test-PantheonNumber $Value) -and $Value -ge $Minimum -and $Value -le 9007199254740991 -and $Value -eq [Math]::Floor([double]$Value)) {
        return [long]$Value
    }
    # Windows PowerShell 5.1 writes an empty function result as {} inside an object.
    # The widget reads the snapshot in a different process and needs an actual JSON null.
    return $null
}

function ConvertFrom-PantheonSubscription($Raw) {
    if ($null -eq $Raw) { return $null }
    return [pscustomobject]@{
        plan = $(if ($Raw.plan -is [string] -and $Raw.plan.Trim()) { $Raw.plan.Trim() } else { $null })
        extraUsedCents = Get-PantheonInteger $Raw.extraUsedCents
        extraCapCents = Get-PantheonInteger $Raw.extraCapCents
        capSource = $(if ($Raw.capSource -in 'owner','provider') { [string]$Raw.capSource } else { $null })
        prepaidCents = Get-PantheonInteger $Raw.prepaidCents
        sessionOffered = $(if ($Raw.sessionOffered -is [bool]) { $Raw.sessionOffered } else { $null })
    }
}

# Parse redeemable on-demand weekly resets from an Olympus reading (or tool-aware fallback when absent).
function ConvertFrom-PantheonRedeemableResets($Reading, [string]$Tool) {
    if ($null -ne $Reading -and $Reading.PSObject.Properties['redeemableResets'] -and $null -ne $Reading.redeemableResets) {
        $raw = $Reading.redeemableResets
        $status = [string]$raw.status
        $source = if ($raw.PSObject.Properties['source'] -and $raw.source -is [string] -and $raw.source.Trim()) { [string]$raw.source.Trim() } else { '' }
        if ($status -in 'available','unsupported','unreadable' -and $source) {
            $count = $null
            if ($status -eq 'available') {
                if ((Test-PantheonNumber $raw.count) -and $raw.count -ge 0 -and $raw.count -eq [Math]::Round($raw.count)) {
                    $count = [int]$raw.count
                }
            } elseif ($status -eq 'unsupported') {
                $count = 0
            }
            if ($status -ne 'available' -or $null -ne $count) {
                $exp = $null
                if ($raw.PSObject.Properties['expiresAt'] -and $null -ne $raw.expiresAt) {
                    $exp = if (Test-PantheonNumber $raw.expiresAt) { [long]$raw.expiresAt } else { ConvertTo-PantheonTimestamp $raw.expiresAt }
                }
                return [pscustomobject]@{ status=$status; count=$count; expiresAt=$exp; source=$source }
            }
        }
    }
    if ($Tool -eq 'antigravity') {
        return [pscustomobject]@{ status='unsupported'; count=0; expiresAt=$null; source='Google Antigravity has no redeemable weekly resets' }
    }
    if ($Tool -eq 'grok') {
        return [pscustomobject]@{ status='unsupported'; count=0; expiresAt=$null; source='xAI Grok has no redeemable weekly resets' }
    }
    return [pscustomobject]@{ status='unreadable'; count=$null; expiresAt=$null; source='Olympus did not report redeemable resets' }
}

function Get-PantheonPropValue($Obj, [string]$Name) {
    if ($null -eq $Obj) { return @{ present = $false; value = $null } }
    if ($Obj -is [Collections.IDictionary]) {
        if ($Obj.Contains($Name)) { return @{ present = $true; value = $Obj[$Name] } }
        return @{ present = $false; value = $null }
    }
    $p = $Obj.PSObject.Properties[$Name]
    if ($null -ne $p) { return @{ present = $true; value = $p.Value } }
    return @{ present = $false; value = $null }
}

function ConvertFrom-PantheonRegistry($Registry, $Machines) {
    $tools = @{ anthropic = 'claude'; openai = 'codex'; google = 'antigravity'; xai = 'grok' }
    $accProp = Get-PantheonPropValue $Registry 'accounts'
    if (-not $accProp.present -or $accProp.value -isnot [array]) {
        throw 'Invalid seat registry: accounts.json is missing array field "accounts".'
    }
    $machineById = @{}
    if ($null -ne $Machines) {
        $sameObj = [object]::ReferenceEquals($Registry, $Machines)
        $mProp = Get-PantheonPropValue $Machines 'machines'
        if (-not $sameObj -and (-not $mProp.present -or $mProp.value -isnot [array])) {
            throw 'Invalid seat registry: machines.json is missing array field "machines".'
        }
        if ($mProp.present -and $null -ne $mProp.value -and $mProp.value -isnot [array]) {
            throw 'Invalid seat registry: field "machines" must be an array.'
        }
        if ($mProp.value -is [array]) {
            for ($mi = 0; $mi -lt $mProp.value.Count; $mi++) {
                $machine = $mProp.value[$mi]
                if ($null -eq $machine -or ($machine -isnot [Management.Automation.PSCustomObject] -and $machine -isnot [Collections.IDictionary])) {
                    throw "Invalid seat registry: machines[$mi] must be an object."
                }
                $mIdProp = Get-PantheonPropValue $machine 'id'
                if (-not $mIdProp.present -or $mIdProp.value -isnot [string] -or -not $mIdProp.value.Trim()) {
                    throw "Invalid seat registry: machines[$mi].id is missing or not a string."
                }
                $mNameProp = Get-PantheonPropValue $machine 'name'
                if ($mNameProp.present -and $null -ne $mNameProp.value -and $mNameProp.value -isnot [string]) {
                    throw "Invalid seat registry: machines[$mi].name must be a string."
                }
                $machineById[[string]$mIdProp.value] = $machine
            }
        }
    }
    $seen = @{}
    for ($ai = 0; $ai -lt $accProp.value.Count; $ai++) {
        $account = $accProp.value[$ai]
        if ($null -eq $account -or ($account -isnot [Management.Automation.PSCustomObject] -and $account -isnot [Collections.IDictionary])) {
            throw "Invalid seat registry: accounts[$ai] must be an object."
        }
        $idProp = Get-PantheonPropValue $account 'id'
        $id = if ($idProp.present -and $idProp.value -is [string]) { $idProp.value } else { '' }
        if ($id -notmatch '^[a-z0-9]+(-[a-z0-9]+)*$') {
            throw "Invalid seat registry: accounts[$ai].id is missing or invalid."
        }
        if ($seen.ContainsKey($id)) {
            throw "Invalid seat registry: duplicate accounts[$ai].id '$id'."
        }
        $labelProp = Get-PantheonPropValue $account 'label'
        if (-not $labelProp.present -or $labelProp.value -isnot [string] -or -not $labelProp.value.Trim()) {
            throw "Invalid seat registry: accounts[$ai].label is missing or not a string (seat '$id')."
        }
        $provProp = Get-PantheonPropValue $account 'provider'
        $tool = if ($provProp.present -and $provProp.value -is [string]) { $tools[$provProp.value] } else { $null }
        if (-not $tool) {
            throw "Invalid seat registry: accounts[$ai].provider is missing or unsupported (seat '$id')."
        }
        $machProp = Get-PantheonPropValue $account 'machines'
        if ($machProp.present -and $null -ne $machProp.value -and $machProp.value -isnot [array]) {
            throw "Invalid seat registry: accounts[$ai].machines must be an array (seat '$id')."
        }
        $ocProp = Get-PantheonPropValue $account 'olympusCollectors'
        if ($ocProp.present -and $null -ne $ocProp.value -and $ocProp.value -isnot [Management.Automation.PSCustomObject] -and $ocProp.value -isnot [Collections.IDictionary]) {
            throw "Invalid seat registry: accounts[$ai].olympusCollectors must be an object (seat '$id')."
        }
        $seen[$id] = $true
        $names = foreach ($key in @($machProp.value)) {
            $machine = $machineById[[string]$key]
            if ($machine.name) { [string]$machine.name } else { [string]$key }
        }
        $machineCollectors = foreach ($key in @($machProp.value)) {
            $machine = $machineById[[string]$key]
            if ($machine.olympusCollector) { $machine.olympusCollector }
            foreach ($alias in $machine.formerCollectorNames) { if ($alias) { $alias } }
        }
        # A quotas collector renamed in Olympus (Zeus Team -> Zeus) keeps its other names in otherNames.quotas.
        $oc = $ocProp.value
        $quotas = if ($null -ne $oc) { [string]$oc.quotas } else { '' }
        $other = if ($null -ne $oc) {
            if ($oc -is [Collections.IDictionary]) { $oc['otherNames'] }
            elseif ($oc.PSObject.Properties['otherNames']) { $oc.otherNames }
        }
        $otherQuotas = if ($null -ne $other) {
            if ($other -is [Collections.IDictionary]) { @($other['quotas']) }
            elseif ($other.PSObject.Properties['quotas']) { @($other.quotas) }
            else { @() }
        } else { @() }
        $collectors = @(@($quotas) + $otherQuotas | Where-Object { $_ })
        [pscustomobject]@{ id=$id; name=[string]$labelProp.value; tool=$tool
            collector=$quotas; collectors=$collectors
            machineCollectors=@($machineCollectors); machine=($names -join ', ') }
    }
}

# Parses a local JSON seat list without GitHub CLI. Accepts:
# - Company Dashboard shape: {"accounts":[...], "machines":[...]} (machines optional)
# - Standalone object shape: {"seats":[...], "machines":[...]} (tool/provider and name/label both accepted)
# - Top-level JSON array:   [{"id":"alpha","name":"Alpha","tool":"claude","collector":"pc-1","machine":"Office"}]
function ConvertFrom-PantheonSeatList($Raw) {
    if ($null -eq $Raw) { throw 'Invalid seat registry: seat list file is empty or unreadable.' }
    if ($Raw -isnot [array] -and $Raw.PSObject.Properties['accounts']) {
        return @(ConvertFrom-PantheonRegistry $Raw $Raw)
    }
    $items = $null
    $machinesList = @()
    if ($Raw -is [array]) {
        $items = @($Raw)
    } elseif ($Raw.PSObject.Properties['seats'] -and $Raw.seats -is [array]) {
        $items = @($Raw.seats)
        if ($Raw.PSObject.Properties['machines'] -and $Raw.machines -is [array]) { $machinesList = @($Raw.machines) }
    } else {
        throw 'Invalid seat registry: seat list must be an array or object with "seats" or "accounts".'
    }
    $toolMap = @{
        claude = 'claude'; anthropic = 'claude'
        codex = 'codex'; openai = 'codex'
        antigravity = 'antigravity'; google = 'antigravity'
        grok = 'grok'; xai = 'grok'
    }
    $machineById = @{}
    foreach ($machine in $machinesList) {
        if ($machine -and $machine.id) { $machineById[[string]$machine.id] = $machine }
    }
    $seen = @{}
    for ($si = 0; $si -lt $items.Count; $si++) {
        $entry = $items[$si]
        if ($null -eq $entry) { throw "Invalid seat registry: seats[$si] must be an object." }
        $id = [string]$entry.id
        $name = if ($entry.PSObject.Properties['label'] -and $entry.label) { ([string]$entry.label).Trim() }
            elseif ($entry.PSObject.Properties['name'] -and $entry.name) { ([string]$entry.name).Trim() }
            else { '' }
        $rawTool = if ($entry.PSObject.Properties['tool'] -and $entry.tool) { ([string]$entry.tool).Trim().ToLowerInvariant() }
            elseif ($entry.PSObject.Properties['provider'] -and $entry.provider) { ([string]$entry.provider).Trim().ToLowerInvariant() }
            else { '' }
        $tool = $toolMap[$rawTool]
        if ($id -notmatch '^[a-z0-9]+(-[a-z0-9]+)*$') { throw "Invalid seat registry: seats[$si].id is missing or invalid." }
        if ($seen.ContainsKey($id)) { throw "Invalid seat registry: duplicate seats[$si].id '$id'." }
        if (-not $name) { throw "Invalid seat registry: seats[$si].name (or label) is missing (seat '$id')." }
        if (-not $tool) { throw "Invalid seat registry: seats[$si].tool (or provider) is missing or unsupported (seat '$id')." }
        $seen[$id] = $true
        $oc = if ($entry.PSObject.Properties['olympusCollectors']) { $entry.olympusCollectors } else { $null }
        $quotas = if ($null -ne $oc -and $oc.quotas) { [string]$oc.quotas }
            elseif ($entry.PSObject.Properties['collector'] -and $entry.collector) { [string]$entry.collector }
            else { '' }
        $other = if ($null -ne $oc) {
            if ($oc -is [Collections.IDictionary]) { $oc['otherNames'] }
            elseif ($oc.PSObject.Properties['otherNames']) { $oc.otherNames }
            else { $null }
        } else { $null }
        $otherQuotas = if ($null -ne $other) {
            if ($other -is [Collections.IDictionary]) { @($other['quotas']) }
            elseif ($other.PSObject.Properties['quotas']) { @($other.quotas) }
            else { @() }
        } else { @() }
        $extraCollectors = if ($entry.PSObject.Properties['collectors'] -and $null -ne $entry.collectors) { @($entry.collectors) } else { @() }
        $collectors = @(@($quotas) + $otherQuotas + $extraCollectors | Where-Object { $_ } | ForEach-Object { [string]$_ } | Select-Object -Unique)
        if (-not $quotas -and $collectors.Count -gt 0) { $quotas = $collectors[0] }
        $machineText = ''
        $machineCollectors = @()
        if ($entry.PSObject.Properties['machines'] -and $null -ne $entry.machines) {
            $names = @(foreach ($key in @($entry.machines)) {
                $machine = $machineById[[string]$key]
                if ($machine -and $machine.name) { [string]$machine.name } elseif ($key) { [string]$key }
            })
            $machineText = $names -join ', '
            $machineCollectors = @(foreach ($key in @($entry.machines)) {
                $machine = $machineById[[string]$key]
                if ($machine -and $machine.olympusCollector) { [string]$machine.olympusCollector }
                if ($machine -and $machine.formerCollectorNames) {
                    foreach ($alias in @($machine.formerCollectorNames)) { if ($alias) { [string]$alias } }
                }
            })
        } elseif ($entry.PSObject.Properties['machine'] -and $entry.machine) {
            $machineText = ([string]$entry.machine).Trim()
        }
        if ($entry.PSObject.Properties['machineCollectors'] -and $null -ne $entry.machineCollectors) {
            $machineCollectors = @($machineCollectors + @($entry.machineCollectors | Where-Object { $_ } | ForEach-Object { [string]$_ }) | Select-Object -Unique)
        }
        [pscustomobject]@{
            id = $id; name = $name; tool = $tool
            collector = $quotas; collectors = @($collectors)
            machineCollectors = @($machineCollectors); machine = $machineText
        }
    }
}

function Read-PantheonCache($Path) {
    if ([IO.File]::Exists($Path)) {
        try { return (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($Path))) } catch { return $null }
    }
    return $null
}

function Read-PantheonJsonValue($Path) {
    if (-not [IO.File]::Exists($Path)) { return $null }
    try {
        $text = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
        if ($text.TrimStart().StartsWith('[')) {
            $wrapped = ConvertFrom-Json -InputObject ('{"items":' + $text + '}')
            return ,@($wrapped.items)
        }
        return (ConvertFrom-Json -InputObject $text)
    } catch { return $null }
}

function Write-PantheonCache($Path, $Value) {
    $temp = Join-Path ([IO.Path]::GetDirectoryName($Path)) ([IO.Path]::GetRandomFileName())
    try {
        [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $Value -Depth 9 -Compress))
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temp, $Path, [NullString]::Value) }
        else { [IO.File]::Move($temp, $Path) }
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}

function Test-PantheonGitHubAuthExpired([string]$Stderr) {
    if ([string]::IsNullOrWhiteSpace($Stderr)) { return $false }
    return ($Stderr -match '(?i)(HTTP\s*401|Bad credentials|not logged into any GitHub hosts|gh auth login|token[^\r\n]*(?:expired|revoked|invalid)|requires authentication|authentication failed)')
}

function Read-PantheonRegistryFile($GitHubCli, [ValidateSet('accounts.json','machines.json')]$File) {
    $info = New-Object Diagnostics.ProcessStartInfo $GitHubCli
    $info.Arguments = "api --hostname github.com -H ""Accept: application/vnd.github.raw+json"" repos/Solarity-AI/company-dashboard/contents/$File"
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = New-Object Text.UTF8Encoding($false, $true)
    $info.StandardErrorEncoding = New-Object Text.UTF8Encoding($false, $true)
    $process = [Diagnostics.Process]::Start($info)
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(8000)) {
            $process.Kill()
            throw 'Company Dashboard registry request timed out.'
        }
        if ($process.ExitCode -ne 0) {
            $errText = $stderr.GetAwaiter().GetResult()
            if (Test-PantheonGitHubAuthExpired $errText) {
                throw 'GitHub CLI sign-in expired. Run "gh auth login" to refresh the seat list.'
            }
            throw 'Could not read Company Dashboard registry.'
        }
        return ConvertFrom-Json ($stdout.GetAwaiter().GetResult())
    } finally { $process.Dispose() }
}

function Read-PantheonSettings($Folder) {
    if (-not $Folder) { return @{ exists = $false; ok = $true; data = $null } }
    $path = Join-Path $Folder 'settings.json'
    if (-not [IO.File]::Exists($path)) { return @{ exists = $false; ok = $true; data = $null } }
    try {
        $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
        $fs = New-Object IO.FileStream($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, $share)
        try {
            $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8, $true)
            try { $text = $sr.ReadToEnd() } finally { $sr.Dispose() }
        } finally { $fs.Dispose() }
        $parsed = ConvertFrom-Json -InputObject $text
        if ($null -eq $parsed -or $parsed -isnot [Management.Automation.PSCustomObject]) {
            return @{ exists = $true; ok = $false; data = $null }
        }
        return @{ exists = $true; ok = $true; data = $parsed }
    } catch { return @{ exists = $true; ok = $false; data = $null } }
}

function Get-PantheonExplicitSeatsFile($Folder) {
    $rawPath = ''
    if (-not [string]::IsNullOrWhiteSpace($env:PANTHEON_SEATS_FILE)) {
        $rawPath = $env:PANTHEON_SEATS_FILE.Trim()
    } else {
        $sf = Read-PantheonSettings $Folder
        if ($sf.exists -and -not $sf.ok) { return @{ configured = $true; path = '' } }
        $settings = $sf.data
        if ($settings -and $settings.PSObject.Properties['seats_file'] -and $null -ne $settings.seats_file) {
            if ($settings.seats_file -isnot [string]) { return @{ configured = $true; path = '' } }
            $rawPath = $settings.seats_file.Trim()
        }
    }
    if (-not $rawPath) { return @{ configured = $false; path = '' } }
    try {
        if ($rawPath.IndexOf('"') -ge 0 -or $rawPath.IndexOfAny([IO.Path]::GetInvalidPathChars()) -ge 0) {
            return @{ configured = $true; path = '' }
        }
        if (-not [IO.Path]::IsPathRooted($rawPath)) { $rawPath = Join-Path $Folder $rawPath }
        return @{ configured = $true; path = $rawPath }
    } catch { return @{ configured = $true; path = '' } }
}

function Get-PantheonRegistry($Folder, [bool]$Refresh) {
    $script:PantheonRegistryStatus = 'ok'
    $script:PantheonRegistryMessage = ''
    $cacheFile = Join-Path $Folder 'seat-registry.json'
    $cached = Read-PantheonCache $cacheFile
    $explicitFile = Get-PantheonExplicitSeatsFile $Folder
    if ($explicitFile.configured) {
        try {
            if (-not $explicitFile.path) { throw 'Invalid seats_file setting.' }
            $raw = Read-PantheonJsonValue $explicitFile.path
            $seats = @(ConvertFrom-PantheonSeatList $raw)
            Write-PantheonCache $cacheFile @{ seats=$seats }
            return $seats
        } catch {
            if ($null -ne $cached.seats) { return $cached.seats }
            if ($_.Exception.Message -like 'Invalid seat registry:*') { throw "Could not read the local seat list file: $($_.Exception.Message)" }
            throw 'Could not read the local seat list file configured in seats_file or PANTHEON_SEATS_FILE.'
        }
    }
    # Also supports a checked-out registry synchronized by the owner. Never send an Olympus token to GitHub.
    if ($env:PANTHEON_REGISTRY_DIR) {
        try {
            $registry = Read-PantheonCache (Join-Path $env:PANTHEON_REGISTRY_DIR 'accounts.json')
            $machines = Read-PantheonCache (Join-Path $env:PANTHEON_REGISTRY_DIR 'machines.json')
            $seats = @(ConvertFrom-PantheonRegistry $registry $machines)
            Write-PantheonCache $cacheFile @{ seats=$seats }
            return $seats
        } catch {
            if ($null -ne $cached.seats) { return $cached.seats }
            throw
        }
    }
    $localFile = Join-Path $Folder 'seats.json'
    if ([IO.File]::Exists($localFile)) {
        try {
            $raw = Read-PantheonJsonValue $localFile
            $seats = @(ConvertFrom-PantheonSeatList $raw)
            Write-PantheonCache $cacheFile @{ seats=$seats }
            return $seats
        } catch {
            if ($null -ne $cached.seats) { return $cached.seats }
            if ($_.Exception.Message -like 'Invalid seat registry:*') { throw "Could not read seats.json: $($_.Exception.Message)" }
            throw 'Could not read seats.json. Fix the JSON format or remove it to use another seat source.'
        }
    }
    if ($null -ne $cached.seats -and -not $Refresh -and
            [IO.File]::GetLastWriteTimeUtc($cacheFile) -gt [DateTime]::UtcNow.AddMinutes(-30)) { return $cached.seats }
    try {
        $gh = (Get-Command gh.exe -ErrorAction Stop).Source
        $accounts = Read-PantheonRegistryFile $gh 'accounts.json'
        $machines = Read-PantheonRegistryFile $gh 'machines.json'
        $seats = @(ConvertFrom-PantheonRegistry $accounts $machines)
        Write-PantheonCache $cacheFile @{ seats=$seats }
        return $seats
    } catch {
        $authExpired = ($_.Exception.Message -like 'GitHub CLI sign-in expired*')
        if ($null -ne $cached.seats) {
            if ($authExpired) {
                $script:PantheonRegistryStatus = 'auth_expired'
                $script:PantheonRegistryMessage = 'GitHub CLI sign-in expired. Showing saved seat list; run "gh auth login" to refresh.'
                Write-PantheonWarn 'registry-auth' $_
            }
            return $cached.seats
        }
        if ($authExpired) {
            $script:PantheonRegistryStatus = 'auth_expired'
            $script:PantheonRegistryMessage = $_.Exception.Message
            throw $_.Exception.Message
        }
        if ($_.Exception.Message -like 'Invalid seat registry:*') { throw $_.Exception.Message }
        throw 'Create seats.json in %LOCALAPPDATA%\PantheonWidget (or set seats_file in settings.json), sign in to GitHub CLI with access to Company Dashboard, or set PANTHEON_REGISTRY_DIR.'
    }
}

# A service that refuses a token answers 401 or 403; anything else is a connection or service problem.
function Test-PantheonRefused($ErrorRecord) {
    $code = 0
    try { $code = [int]$ErrorRecord.Exception.Response.StatusCode } catch { $code = 0 }
    return ($code -in 401,403 -or [string]$ErrorRecord.Exception.Message -match '\((401|403)\)')
}

# A failure the snapshot survives goes to stderr as "warn: <where> <HTTP status or error type>", which the widget
# logs, so the cause is not lost. Never the message or the reply body: they can echo a token.
function Write-PantheonWarn([string]$Where, $ErrorRecord) {
    $why = ''
    try { $why = [string][int]$ErrorRecord.Exception.Response.StatusCode } catch { $why = '' }
    if ((-not $why -or $why -eq '0') -and [string]$ErrorRecord.Exception.Message -match '\((\d{3})\)') { $why = $Matches[1] }
    if (-not $why -or $why -eq '0') { $why = $ErrorRecord.Exception.GetType().Name }
    try { [Console]::Error.WriteLine("warn: $Where $why") } catch { $null = $_ }
}

$script:DefaultOlympusUrl = 'https://olympus-pantheon.up.railway.app/api/mcp'
$script:DefaultDashboardUrl = 'https://dashboard.solarityai.com/api/scores/today'

# Validates a configured endpoint address. Empty/omitted uses the default; a non-empty invalid or non-HTTPS remote
# address fails closed so a misconfiguration never sends a Bearer token over plaintext HTTP or to the wrong host.
function Resolve-PantheonEndpointUrl([string]$Value, [string]$Default, [string]$Label) {
    if ([string]::IsNullOrWhiteSpace($Value)) { return @{ ok = $true; url = $Default; error = '' } }
    $raw = $Value.Trim()
    $uri = $null
    if ($raw -match '[\r\n\t\s]' -or -not [Uri]::TryCreate($raw, [UriKind]::Absolute, [ref]$uri) -or
            -not [string]::IsNullOrEmpty($uri.UserInfo) -or [string]::IsNullOrWhiteSpace($uri.Host)) {
        return @{ ok = $false; url = $null; error = "Invalid $Label address. Use an https:// URL (or http://localhost)." }
    }
    $scheme = $uri.Scheme.ToLowerInvariant()
    if ($scheme -ne 'https' -and -not ($scheme -eq 'http' -and $uri.IsLoopback)) {
        return @{ ok = $false; url = $null; error = "Invalid $Label address. Use an https:// URL (or http://localhost)." }
    }
    return @{ ok = $true; url = $uri.AbsoluteUri; error = '' }
}

function Resolve-PantheonConfiguredEndpoint($SettingsState, [string]$EnvValue, [string]$Default, [string]$Label) {
    if (-not [string]::IsNullOrWhiteSpace($EnvValue)) { return Resolve-PantheonEndpointUrl $EnvValue $Default $Label }
    if ($SettingsState.exists -and -not $SettingsState.ok) {
        return @{ ok = $false; url = $null; error = "settings.json could not be read. Fix $Label or remove the corrupt file before connecting." }
    }
    $settings = $SettingsState.data
    if ($settings -and $settings.PSObject.Properties[$Label] -and $null -ne $settings.$Label) {
        if ($settings.$Label -isnot [string]) {
            return @{ ok = $false; url = $null; error = "Invalid $Label address. Use an https:// URL (or http://localhost)." }
        }
        return Resolve-PantheonEndpointUrl $settings.$Label $Default $Label
    }
    return Resolve-PantheonEndpointUrl '' $Default $Label
}

function Get-PantheonEndpoints([string]$Folder) {
    $sf = Read-PantheonSettings $Folder
    return @{
        olympus = Resolve-PantheonConfiguredEndpoint $sf $env:PANTHEON_OLYMPUS_URL $script:DefaultOlympusUrl 'olympus_url'
        dashboard = Resolve-PantheonConfiguredEndpoint $sf $env:PANTHEON_DASHBOARD_URL $script:DefaultDashboardUrl 'dashboard_url'
    }
}

function Test-PantheonTimeout($ErrorRecord) {
    if ($null -eq $ErrorRecord) { return $false }
    $ex = $ErrorRecord.Exception
    while ($null -ne $ex) {
        if ($ex -is [TimeoutException] -or $ex -is [Threading.Tasks.TaskCanceledException]) { return $true }
        if ($ex -is [Net.WebException] -and $ex.Status -eq [Net.WebExceptionStatus]::Timeout) { return $true }
        if ($ex.Message -match '(?i)\b(timed?\s*out|timeout)\b') { return $true }
        $ex = $ex.InnerException
    }
    return $false
}

function Get-PantheonReadings([Security.SecureString]$Token, [string]$Uri = $script:DefaultOlympusUrl, [int]$RetryDelayMs = 500) {
    $request = @{ jsonrpc='2.0'; id=1; method='tools/call'; params=@{
        name='olympus_ai_usage'; arguments=@{crossDomain=$true}
    }} | ConvertTo-Json -Depth 5 -Compress
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Token)
    $reply = $null
    try {
        $headers = @{ Authorization = 'Bearer ' + [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
            Accept = 'application/json, text/event-stream' }
        for ($attempt = 0; $attempt -lt 2; $attempt++) {
            try {
                $reply = Invoke-RestMethod -Method Post -Uri $Uri -Headers $headers -Body $request -ContentType 'application/json' -MaximumRedirection 0 -TimeoutSec 12 -ErrorAction Stop
                break
            } catch {
                if ($attempt -eq 0 -and (Test-PantheonTimeout $_)) {
                    if ($RetryDelayMs -gt 0) { Start-Sleep -Milliseconds $RetryDelayMs }
                    continue
                }
                throw
            }
        }
    } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    if ($reply.error -or $reply.result.isError -or $reply.result.structuredContent.quotas.readings -isnot [array]) {
        throw 'Olympus could not return quota readings.'
    }
    return $reply.result.structuredContent.quotas.readings
}

# Olympus names the AI account of a reading (Zeus, Apollo...): match by that name (or a former name in
# otherNames.quotas), tie-breaking seats that share a label by collector, and skip readings named for an
# unlisted account. Older readings without an account name still fall back to collector matching (and an
# unregistered collector stays unambiguous for a single seat).
function Get-PantheonSeatReadings($Seats, $Readings) {
    $bySeat = @{}
    foreach ($reading in $Readings) {
        if (-not $reading.collector) { continue }
        $matches = @($Seats | Where-Object tool -eq $reading.tool)
        if (-not $matches.Count) { continue }
        $readingAccount = ''
        if ($reading -is [Collections.IDictionary]) {
            if ($reading['account']) { $readingAccount = ([string]$reading['account']).Trim() }
        } elseif ($reading.PSObject.Properties['account'] -and $reading.account) {
            $readingAccount = ([string]$reading.account).Trim()
        }
        if ($readingAccount) {
            $named = @($matches | Where-Object name -eq $readingAccount)
            if (-not $named.Count) { $named = @($matches | Where-Object { $readingAccount -in @($_.collectors) }) }
            $matches = $named
        }
        if ($matches.Count -gt 1) {
            $primary = @($matches | Where-Object { $reading.collector -in @($_.collectors) })
            if ($primary.Count) { $matches = $primary }
            else { $matches = @($matches | Where-Object { $reading.collector -in $_.machineCollectors }) }
        }
        if ($matches.Count -eq 1) { $bySeat[$matches[0].id] += @($reading) }
    }
    return $bySeat
}

function Get-PantheonStaleCause($Readings, $Best) {
    $candidates = @()
    if ($null -ne $Best -and $null -ne $Best.reading) { $candidates += $Best.reading }
    foreach ($r in @($Readings)) { if ($null -ne $r) { $candidates += $r } }
    foreach ($r in $candidates) {
        if ($r.PSObject.Properties['staleCause'] -and $r.staleCause -is [string] -and $r.staleCause.Trim()) {
            # Olympus's own cause says since when; a reading the collector reported as unreadable adds why.
            $said = $r.staleCause.Trim()
            $why = Get-PantheonErrorCause @($candidates | Where-Object { -not ($_.PSObject.Properties['staleCause'] -and $_.staleCause) })
            if ($why -and $why -ne 'not installed here' -and $said -notlike "*$why*") { return "$said · $why" }
            return $said
        }
    }
    return (Get-PantheonErrorCause $candidates)
}

# The cause the 1st unreadable reading names by its error code ($null when none carries a code).
function Get-PantheonErrorCause($Candidates) {
    $candidates = @($Candidates | Where-Object { $null -ne $_ })
    $fallback = $null
    foreach ($r in $candidates) {
        $code = if ($r.PSObject.Properties['errorCode'] -and $r.errorCode) { [string]$r.errorCode } else { '' }
        if (-not $code) { continue }
        if ($code -eq 'script_missing') {
            if (-not $fallback) { $fallback = 'not installed here' }
            continue
        }
        $where = if ($r.collector) { [string]$r.collector } else { 'collector' }
        return $(switch ($code) {
            { $_ -in 'http_401','http_403','auth_expired' } { "sign-in expired on $where" }
            { $_ -in 'auth_missing','auth_unreadable','auth_malformed' } { "not signed in on $where" }
            'http_429' { "rate-limited on $where" }
            'network' { "no connection from $where" }
            'timeout' { "service timed out on $where" }
            { $_ -in 'run_failed','bad_output','internal' } { "reader failed on $where" }
            default { "collector error ($code) on $where" }
        })
    }
    return $fallback
}

function Test-PantheonFableWindow($Window) {
    if ($null -eq $Window -or $Window.kind -ne 'weekly') { return $false }
    $name = if ($Window.PSObject.Properties['name'] -and $Window.name) { [string]$Window.name } else { '' }
    $id = if ($Window.PSObject.Properties['id'] -and $Window.id) { [string]$Window.id } else { '' }
    return ($name.Trim() -ieq 'Fable' -or $id -imatch '(^|:)seven_day_fable$')
}

# For a Claude seat, pick whichever weekly limit is MORE USED (higher used %).
# On a tie or when Fable is not available, show all models.
function Select-PantheonClaudeWeekly($AllModels, $Fable) {
    $hasAll = ($null -ne $AllModels -and $null -ne $AllModels.used)
    $hasFable = ($null -ne $Fable -and $null -ne $Fable.used)
    if ($hasFable -and (-not $hasAll -or [double]$Fable.used -gt [double]$AllModels.used)) {
        return @{ activeLimit = 'fable'; active = $Fable }
    }
    return @{ activeLimit = 'all'; active = $AllModels }
}

function ConvertFrom-PantheonWeeklyWindow($Window, [string]$Tool, [long]$Now, [bool]$Stale) {
    if ($null -eq $Window) { return $null }
    $used = Get-PantheonPercent $Window.usedPercent
    $reset = ConvertTo-PantheonTimestamp $Window.resetsAt
    if ($null -eq $used -or $Window.resetPassed -or ($null -ne $reset -and $reset -le $Now)) { return $null }
    $whole = Get-PantheonWholePercent $Window $Tool $used
    $pace2h = $null; $pace24h = $null; $partial = $false
    $last6h = $null; $last24h = $null
    $noValue = 'Olympus sent no value for this span.'
    $last6hNote = 'No current reading, so the recent use is unknown.'
    $last24hNote = $last6hNote
    if (-not $Stale) {
        $pace2h = Get-PantheonRate $Window.pace2h
        $pace24h = Get-PantheonRate $Window.pace24h
        $partial = $null -ne $pace2h -and $Window.pace2hPartial -is [bool] -and $Window.pace2hPartial
        $last6h = Get-PantheonRecentUse $Window.usedLast6h
        $last24h = Get-PantheonRecentUse $Window.usedLast24h
        $last6hNote = if ($null -ne $last6h) { '' } elseif ($Window.usedLast6hNote -is [string] -and $Window.usedLast6hNote) { $Window.usedLast6hNote } else { $noValue }
        $last24hNote = if ($null -ne $last24h) { '' } elseif ($Window.usedLast24hNote -is [string] -and $Window.usedLast24hNote) { $Window.usedLast24hNote } else { $noValue }
    }
    return [pscustomobject]@{
        used = $used; whole = [bool]$whole; reset = $reset
        pace2h = $pace2h; pace2hPartial = [bool]$partial; pace24h = $pace24h
        last6h = $last6h; last24h = $last24h; last6hNote = $last6hNote; last24hNote = $last24hNote
    }
}

function Update-PantheonHistory($PriorHistory, $PriorReset, $CurrentUsed, $CurrentReset, [long]$Observed, [bool]$UseLive, [long]$Now, [long]$WindowSeconds = 604800) {
    $oldestWeekly = [long]$Now - $WindowSeconds
    $list = @(if ($null -ne $PriorHistory -and ($null -eq $CurrentReset -or $CurrentReset -gt $Now) -and
            ($null -eq $CurrentReset -or ($null -ne $PriorReset -and [Math]::Abs([long]$PriorReset - [long]$CurrentReset) -le 3600))) {
        foreach ($point in $PriorHistory) {
            if ($point.t -gt $oldestWeekly -and (-not $UseLive -or $point.t -lt $Observed) -and
                    ($null -eq $CurrentReset -or $point.t -ge ([long]$CurrentReset - $WindowSeconds))) { $point }
        }
    })
    if ($UseLive -and $null -ne $CurrentUsed) { $list += [pscustomobject]@{ t = $Observed; p = $CurrentUsed } }
    return ,@($list)
}

function Get-PantheonPoolReading($Readings, $Pool, $Now) {
    # Olympus publishes window names. Each pool can come from a different push.
    # Only error-free readings provide live values; errored pushes stay available for staleCause without hiding good readings.
    $best = $null
    foreach ($reading in $Readings) {
        if ($reading.errorCode) { continue }
        $observed = ConvertTo-PantheonTimestamp $reading.observedAt
        if ($null -eq $observed -or $observed -gt $Now + 60 -or ($best -and $observed -le $best.observed)) { continue }
        $windows = if ($Pool -eq 'main') {
            $reading.windows | Where-Object { $_.name -in 'Week','Session' }
        } else { $reading.windows | Where-Object { $_.name -like "$Pool *" } }
        $week = $windows | Where-Object kind -eq 'weekly' | Select-Object -First 1
        $weekly = Get-PantheonPercent $week.usedPercent
        $reset = ConvertTo-PantheonTimestamp $week.resetsAt
        $fable = $null
        if ($Pool -eq 'main') {
            $fableCand = $reading.windows | Where-Object { Test-PantheonFableWindow $_ } | Select-Object -First 1
            if ($null -ne $fableCand) {
                $fableUsed = Get-PantheonPercent $fableCand.usedPercent
                $fableReset = ConvertTo-PantheonTimestamp $fableCand.resetsAt
                if ($null -ne $fableUsed -and -not $fableCand.resetPassed -and ($null -eq $fableReset -or $fableReset -gt $Now)) {
                    $fable = $fableCand
                }
            }
        }
        $weekOk = ($null -ne $weekly -and -not $week.resetPassed -and ($null -eq $reset -or $reset -gt $Now))
        if (-not $weekOk -and $null -eq $fable) { continue }
        $best = @{ observed=$observed; weekly=$(if ($weekOk) { $weekly } else { $null }); reset=$(if ($weekOk) { $reset } else { $null }); reading=$reading
            week=$(if ($weekOk) { $week } else { $null }); fable=$fable
            session=($windows | Where-Object kind -eq 'session' | Select-Object -First 1) }
    }
    return $best
}

function Get-PantheonRows($Seats, $Readings, $Previous, [long]$Now, [bool]$Unavailable) {
    $prior = @{}
    foreach ($row in $Previous) { if ($row.id) { $prior[$row.id] = $row } }
    $bySeat = Get-PantheonSeatReadings $Seats $Readings
    $rows = foreach ($seat in $Seats) {
        $pools = if ($seat.tool -eq 'antigravity') { 'Gemini', 'Claude and GPT' } else { 'main' }
        foreach ($pool in $pools) {
            $id = $seat.id
            $name = $seat.name
            if ($pool -ne 'main') {
                $suffix = if ($pool -eq 'Gemini') { 'gemini' } else { 'claude-gpt' }
                $id = "$($seat.id):$suffix"
                $name = "$($seat.name) · $pool"
            }
            $old = $prior[$id]
            $best = Get-PantheonPoolReading $bySeat[$seat.id] $pool $Now
            $cached = Get-PantheonPercent $old.weekly
            $cachedTime = $old.lastRead
            # A 1.0 cache may have cleared the displayed share but kept a real history point.
            if ($null -eq $cached -and $old.history.Count -gt 0) {
                $point = $old.history[-1]
                $cached = Get-PantheonPercent $point.p
                $cachedTime = $point.t
            }
            if ($null -eq $cachedTime -or $cachedTime -gt $Now + 60 -or ($null -ne $old.reset -and $old.reset -le $Now)) { $cached = $null }
            $useLive = $best -and ($null -eq $cached -or $best.observed -ge $cachedTime)
            $observed = if ($useLive) { $best.observed } else { $cachedTime }
            $weeklySeconds = if ($useLive) { Get-PantheonInteger $best.week.windowSeconds 1 } else { Get-PantheonInteger $old.weeklySeconds 1 }
            $sessionSeconds = if ($useLive) { Get-PantheonInteger $best.session.windowSeconds 1 } else { Get-PantheonInteger $old.sessionSeconds 1 }
            # Legacy snapshots omit the duration. A weekly observation still expires after a week.
            $historySeconds = if ($weeklySeconds) { $weeklySeconds } else { 604800 }
            $oldestWeekly = [long]$Now - [long]$historySeconds
            $stale = $Unavailable -or -not $useLive -or ($null -ne $observed -and $Now - $observed -gt 1800)

            $weeklyAllObj = $null
            $weeklyFableObj = $null
            $activeLimit = 'all'
            if ($seat.tool -eq 'claude' -and $pool -eq 'main') {
                $priorHistAll = if ($old -and $old.PSObject.Properties['historyAll']) { $old.historyAll } elseif ($old -and (-not $old.PSObject.Properties['activeLimit'] -or $old.activeLimit -ne 'fable')) { $old.history } else { @() }
                $priorResetAll = if ($old -and $old.PSObject.Properties['weeklyAll'] -and $old.weeklyAll) { $old.weeklyAll.reset } elseif ($old -and (-not $old.PSObject.Properties['activeLimit'] -or $old.activeLimit -ne 'fable')) { $old.reset } else { $null }
                $priorHistFable = if ($old -and $old.PSObject.Properties['historyFable']) { $old.historyFable } else { @() }
                $priorResetFable = if ($old -and $old.PSObject.Properties['weeklyFable'] -and $old.weeklyFable) { $old.weeklyFable.reset } elseif ($old -and $old.PSObject.Properties['activeLimit'] -and $old.activeLimit -eq 'fable') { $old.reset } else { $null }
                if ($useLive) {
                    if ($null -eq $observed -or $observed -gt $oldestWeekly) {
                        $weeklyAllObj = ConvertFrom-PantheonWeeklyWindow $best.week $seat.tool $Now $stale
                        if ($null -ne $weeklyAllObj -and $null -eq $weeklyAllObj.reset -and $null -ne $priorResetAll -and $priorResetAll -gt $Now) {
                            $weeklyAllObj.reset = $priorResetAll
                        }
                        $weeklyFableObj = ConvertFrom-PantheonWeeklyWindow $best.fable $seat.tool $Now $stale
                        if ($null -ne $weeklyFableObj -and $null -eq $weeklyFableObj.reset -and $null -ne $priorResetFable -and $priorResetFable -gt $Now) {
                            $weeklyFableObj.reset = $priorResetFable
                        }
                    }
                } elseif ($null -ne $observed -and $observed -gt $oldestWeekly) {
                    if ($old -and $old.PSObject.Properties['weeklyAll'] -and $null -ne $old.weeklyAll) {
                        $ca = Get-PantheonPercent $old.weeklyAll.used
                        if ($null -ne $ca -and ($null -eq $old.weeklyAll.reset -or $old.weeklyAll.reset -gt $Now)) {
                            $weeklyAllObj = [pscustomobject]@{ used=$ca; whole=[bool]$old.weeklyAll.whole; reset=$old.weeklyAll.reset
                                pace2h=$null; pace2hPartial=$false; pace24h=$null; last6h=$null; last24h=$null
                                last6hNote='No current reading, so the recent use is unknown.'; last24hNote='No current reading, so the recent use is unknown.' }
                        }
                    } elseif ($null -ne $cached) {
                        $cw = if ($old -and $old.PSObject.Properties['weeklyWhole'] -and $old.weeklyWhole -is [bool]) { [bool]$old.weeklyWhole } else { Get-PantheonWholePercent $null $seat.tool $cached }
                        $weeklyAllObj = [pscustomobject]@{ used=$cached; whole=$cw; reset=$old.reset
                            pace2h=$null; pace2hPartial=$false; pace24h=$null; last6h=$null; last24h=$null
                            last6hNote='No current reading, so the recent use is unknown.'; last24hNote='No current reading, so the recent use is unknown.' }
                    }
                    if ($old -and $old.PSObject.Properties['weeklyFable'] -and $null -ne $old.weeklyFable) {
                        $cf = Get-PantheonPercent $old.weeklyFable.used
                        if ($null -ne $cf -and ($null -eq $old.weeklyFable.reset -or $old.weeklyFable.reset -gt $Now)) {
                            $weeklyFableObj = [pscustomobject]@{ used=$cf; whole=[bool]$old.weeklyFable.whole; reset=$old.weeklyFable.reset
                                pace2h=$null; pace2hPartial=$false; pace24h=$null; last6h=$null; last24h=$null
                                last6hNote='No current reading, so the recent use is unknown.'; last24hNote='No current reading, so the recent use is unknown.' }
                        }
                    }
                }
                $selectedWeekly = Select-PantheonClaudeWeekly $weeklyAllObj $weeklyFableObj
                $activeLimit = $selectedWeekly.activeLimit
                $activeWin = $selectedWeekly.active
                $weekly = if ($null -ne $activeWin) { $activeWin.used } else { $null }
                $reset = if ($null -ne $activeWin) { $activeWin.reset } else { $null }
                $weeklyWhole = if ($null -ne $activeWin) { [bool]$activeWin.whole } else { $false }
                $pace2h = if ($null -ne $activeWin) { $activeWin.pace2h } else { $null }
                $pace24h = if ($null -ne $activeWin) { $activeWin.pace24h } else { $null }
                $partial = if ($null -ne $activeWin) { [bool]$activeWin.pace2hPartial } else { $false }
                $last6h = if ($null -ne $activeWin) { $activeWin.last6h } else { $null }
                $last24h = if ($null -ne $activeWin) { $activeWin.last24h } else { $null }
                $last6hNote = if ($null -ne $activeWin) { $activeWin.last6hNote } else { 'No current reading, so the recent use is unknown.' }
                $last24hNote = if ($null -ne $activeWin) { $activeWin.last24hNote } else { 'No current reading, so the recent use is unknown.' }

                $historyAll = Update-PantheonHistory $priorHistAll $priorResetAll $(if ($weeklyAllObj) { $weeklyAllObj.used }) $(if ($weeklyAllObj) { $weeklyAllObj.reset }) $(if ($observed) { $observed } else { 0 }) $useLive $Now $historySeconds
                $historyFable = Update-PantheonHistory $priorHistFable $priorResetFable $(if ($weeklyFableObj) { $weeklyFableObj.used }) $(if ($weeklyFableObj) { $weeklyFableObj.reset }) $(if ($observed) { $observed } else { 0 }) $useLive $Now $historySeconds
                $history = @(if ($activeLimit -eq 'fable') { $historyFable } else { $historyAll })
            } else {
                $weekly = if ($useLive) { $best.weekly } else { $cached }
                if ($null -ne $observed -and $observed -le $oldestWeekly) { $weekly = $null }
                $reset = if ($useLive) { $best.reset } else { $old.reset }
                if ($null -eq $reset -and $old.reset -gt $Now) { $reset = $old.reset }
                $weeklyWhole = if ($null -eq $weekly) { $false }
                    elseif ($useLive) { Get-PantheonWholePercent $best.week $seat.tool $weekly }
                    elseif ($old -and $old.PSObject.Properties['weeklyWhole'] -and $old.weeklyWhole -is [bool]) { [bool]$old.weeklyWhole }
                    else { Get-PantheonWholePercent $null $seat.tool $weekly }
                $history = Update-PantheonHistory $(if ($old) { $old.history }) $(if ($old) { $old.reset }) $weekly $reset $(if ($observed) { $observed } else { 0 }) $useLive $Now $historySeconds
                $historyAll = $history
                $historyFable = @()
                $pace2h = $null; $pace24h = $null; $partial = $false
                $last6h = $null; $last24h = $null
                $last6hNote = 'No current reading, so the recent use is unknown.'; $last24hNote = $last6hNote
                if (-not $stale -and $null -ne $best.week) {
                    $pace2h = Get-PantheonRate $best.week.pace2h
                    $pace24h = Get-PantheonRate $best.week.pace24h
                    $partial = $null -ne $pace2h -and $best.week.pace2hPartial -is [bool] -and $best.week.pace2hPartial
                    $last6h = Get-PantheonRecentUse $best.week.usedLast6h
                    $last24h = Get-PantheonRecentUse $best.week.usedLast24h
                    $noValue = 'Olympus sent no value for this span.'
                    $last6hNote = if ($null -ne $last6h) { '' } elseif ($best.week.usedLast6hNote -is [string] -and $best.week.usedLast6hNote) { $best.week.usedLast6hNote } else { $noValue }
                    $last24hNote = if ($null -ne $last24h) { '' } elseif ($best.week.usedLast24hNote -is [string] -and $best.week.usedLast24hNote) { $best.week.usedLast24hNote } else { $noValue }
                }
            }

            $five = $null
            $fiveWhole = $false
            $sessionReset = $null
            if (-not $stale -and $null -ne $best.session) {
                $sessionReset = ConvertTo-PantheonTimestamp $best.session.resetsAt
                if (-not $best.session.resetPassed -and ($null -eq $sessionReset -or $sessionReset -gt $Now)) {
                    $five = Get-PantheonPercent $best.session.usedPercent
                    $fiveWhole = Get-PantheonWholePercent $best.session $seat.tool $five
                }
            }
            # The shared detail card accepts the same scoped-limit shape as the single-seat collectors.
            # Exclude Fable from scoped on Claude seats: extended view renders Week · Fable explicitly.
            $scoped = @(if (-not $stale -and $pool -eq 'main') {
                foreach ($limit in $best.reading.windows) {
                    if (-not $limit.name -or $limit.name -in 'Week','Session' -or $limit.resetPassed) { continue }
                    if ($seat.tool -eq 'claude' -and (Test-PantheonFableWindow $limit)) { continue }
                    $used = Get-PantheonPercent $limit.usedPercent
                    $limitReset = ConvertTo-PantheonTimestamp $limit.resetsAt
                    if ($null -eq $used -or ($limitReset -and $limitReset -le $Now)) { continue }
                    [pscustomobject]@{id=("$($limit.kind):$($limit.name)"); name=$limit.name; kind=$limit.kind
                        used=$used; left=[Math]::Round((100.0 - $used), 2); resets_at=$limit.resetsAt; window_seconds=$limit.windowSeconds
                        whole_percent=(Get-PantheonWholePercent $limit $seat.tool $used)}
                }
            })
            $redeemableResets = if ($useLive) { ConvertFrom-PantheonRedeemableResets $best.reading $seat.tool }
                elseif ($old -and $old.PSObject.Properties['redeemableResets'] -and $null -ne $old.redeemableResets) { $old.redeemableResets }
                else { ConvertFrom-PantheonRedeemableResets $null $seat.tool }
            $subscription = if ($seat.tool -eq 'grok') {
                if ($useLive) { ConvertFrom-PantheonSubscription $best.reading.subscription }
                else { ConvertFrom-PantheonSubscription $old.subscription }
            } else { $null }
            $staleCause = $null
            if ($stale) {
                $staleCause = Get-PantheonStaleCause $bySeat[$seat.id] $best
                if (-not $staleCause -and $Unavailable) {
                    $staleCause = if ($old -and $old.PSObject.Properties['staleCause'] -and $old.staleCause) { [string]$old.staleCause } else { 'Olympus could not be reached' }
                }
            }
            [pscustomobject]@{id=$id; seatId=$seat.id; tool=$seat.tool; subscription=$subscription;
                weeklySeconds=$weeklySeconds; sessionSeconds=$sessionSeconds; name=$name; machine=$seat.machine; weekly=$weekly;
                weeklyWhole=[bool]$weeklyWhole; fiveHourWhole=[bool]$fiveWhole;
                activeLimit=$activeLimit; weeklyAll=$weeklyAllObj; weeklyFable=$weeklyFableObj;
                pace2h=$pace2h; pace2hPartial=$partial; pace24h=$pace24h;
                last6h=$last6h; last24h=$last24h; last6hNote=$last6hNote; last24hNote=$last24hNote;
                fiveHour=$five; reset=$reset; sessionReset=$sessionReset; lastRead=$observed;
                redeemableResets=$redeemableResets;
                stale=[bool]$stale; staleCause=$staleCause; history=$history; historyAll=$historyAll; historyFable=$historyFable; scoped=$scoped}
        }
    }
    $rows | Sort-Object @{Expression={$_.stale}}, @{Expression={$_.weekly};Descending=$true}, name, id
}

# Company Dashboard counts a score day in Chicago time, so a reply for another day is yesterday's or tomorrow's.
function Get-PantheonChicagoDay([long]$Now) {
    $zone = [TimeZoneInfo]::FindSystemTimeZoneById('Central Standard Time')
    $local = [TimeZoneInfo]::ConvertTime([DateTimeOffset]::FromUnixTimeSeconds($Now), $zone)
    return $local.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
}

function Test-PantheonNumber($Value) {
    return ($null -ne $Value -and $Value -isnot [bool] -and $Value -isnot [string] -and $Value -is [ValueType])
}

# Returns one checked score, or $null when any field is malformed. Points lost follow the dashboard:
# each part's nominal weight is spread over the parts that had data.
function ConvertFrom-PantheonDayScore($Seat) {
    if ([string]$Seat.id -notmatch '^[a-z0-9]+(-[a-z0-9]+)*$' -or $Seat.parts -isnot [array]) { return $null }
    $score = $Seat.score
    if ($null -ne $score) {
        if (-not (Test-PantheonNumber $score) -or $score -lt 0 -or $score -gt 100 -or $score -ne [Math]::Round($score)) { return $null }
        $score = [int]$score
    }
    $band = [string]$Seat.band
    if ($band -notin 'green','amber','red','unknown' -or (($null -eq $score) -ne ($band -eq 'unknown'))) { return $null }
    $observed = 0.0
    foreach ($part in $Seat.parts) {
        if (-not $part.key -or -not $part.label -or -not (Test-PantheonNumber $part.weight) -or $part.weight -le 0) { return $null }
        if ($null -ne $part.share) {
            if (-not (Test-PantheonNumber $part.share) -or $part.share -lt 0 -or $part.share -gt 1) { return $null }
            $observed += [double]$part.weight
        }
    }
    $parts = @(foreach ($part in $Seat.parts) {
        $lost = if ($null -ne $part.share -and $observed -gt 0) { 100.0 * [double]$part.weight / $observed * (1.0 - [double]$part.share) } else { $null }
        $why = ([string]$part.why) -replace '^Lost [0-9.,]+ points?: ', ''
        [pscustomobject]@{ key=[string]$part.key; label=[string]$part.label; weight=[double]$part.weight; lost=$lost; why=$why }
    })
    $weakest = $parts | Where-Object key -eq ([string]$Seat.weakest) | Select-Object -First 1
    [pscustomobject]@{ id=[string]$Seat.id; score=$score; band=$band; weakest=$(if ($weakest) { $weakest.key } else { $null })
        weakestWhy=$(if ($weakest) { $weakest.why } else { $null }); computedAt=[string]$Seat.computedAt; parts=$parts }
}

function Get-PantheonDayScores([Security.SecureString]$Token, [string]$Uri = $script:DefaultDashboardUrl) {
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Token)
    try {
        $headers = @{ Authorization = 'Bearer ' + [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr); Accept = 'application/json' }
        return (Invoke-RestMethod -Method Get -Uri $Uri -Headers $headers -MaximumRedirection 0 -TimeoutSec 8 -ErrorAction Stop)
    } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}

# A score problem only sets scoresStatus: the weekly rows and status never depend on it.
function Get-PantheonScoreState($Folder, [bool]$Refresh, [long]$Now, $Endpoint = $null) {
    $result = @{ status='ok'; message=''; byId=@{} }
    $token = Get-PantheonToken -Kind scores
    if ($null -eq $token) {
        $result.status = 'no_token'
        $result.message = 'Add the Company Dashboard score token to see each seat''s score for today.'
        return $result
    }
    if ($null -eq $Endpoint) { $Endpoint = (Get-PantheonEndpoints $Folder).dashboard }
    if (-not $Endpoint.ok) {
        $result.status = 'unavailable'
        $result.message = $Endpoint.error
        return $result
    }
    $today = Get-PantheonChicagoDay $Now
    $file = Join-Path $Folder 'day-scores.json'
    $cached = Read-PantheonCache $file
    $sameSource = ($cached -and (-not $cached.PSObject.Properties['sourceUrl'] -or [string]$cached.sourceUrl -eq $Endpoint.url))
    $cacheToday = $sameSource -and [string]$cached.day -eq $today -and $cached.seats -is [array]
    $reply = $null
    if ($cacheToday -and -not $Refresh -and [IO.File]::GetLastWriteTimeUtc($file) -gt [DateTime]::UtcNow.AddMinutes(-5)) { $reply = $cached }
    else {
        try {
            $live = Get-PantheonDayScores $token $Endpoint.url
            if ([string]$live.day -ne $today -or $live.seats -isnot [array]) { throw 'Score reply is not for today.' }
            $reply = [pscustomobject]@{ day=$today; sourceUrl=$Endpoint.url; seats=$live.seats }
            Write-PantheonCache $file $reply
        } catch {
            Write-PantheonWarn 'scores' $_
            if (Test-PantheonRefused $_) {
                $result.status = 'unauthorized'
                $result.message = 'Company Dashboard refused the score token. Add a current one.'
                return $result
            }
            if ($cacheToday) { $reply = $cached }
            else {
                $result.status = 'unavailable'
                $result.message = 'Scores for today are unavailable right now.'
                return $result
            }
        }
    }
    foreach ($seat in $reply.seats) {
        $checked = ConvertFrom-PantheonDayScore $seat
        if ($checked -and -not $result.byId.ContainsKey($checked.id)) { $result.byId[$checked.id] = $checked }
    }
    return $result
}

function Write-PantheonCollectorHeartbeat([string]$Folder) {
    if (-not $Folder) { return }
    try { [IO.File]::WriteAllText((Join-Path $Folder 'collector-heartbeat'), [DateTime]::UtcNow.ToString('o')) } catch { $null = $_ }
}

function Get-PantheonSnapshot([bool]$Refresh) {
    $folder = Join-Path $env:LOCALAPPDATA 'PantheonWidget'
    [void][IO.Directory]::CreateDirectory($folder)
    try {
        $state = [ordered]@{ schema_version=1; status='ok'; message=''; registryStatus='ok'; registryMessage=''; seats=@() }
        $token = Get-PantheonToken
        if ($null -eq $token) {
            $state.status = 'no_token'
            $state.message = 'Create a read-only Olympus token under Settings > AI tool access (olympus.read), then add it here.'
            return $state
        }
        try { $seats = @(Get-PantheonRegistry $folder $Refresh) }
        catch {
            Write-PantheonWarn 'registry' $_
            $state.status = 'error'
            if ($_.Exception.Message -like 'GitHub CLI sign-in expired*') {
                $state.registryStatus = 'auth_expired'
                $state.registryMessage = $_.Exception.Message
                $state.message = $_.Exception.Message
            } elseif ($_.Exception.Message -like '*Invalid seat registry:*') {
                $state.message = $_.Exception.Message
            } else {
                $state.message = 'Seat list unavailable. Add seats.json in %LOCALAPPDATA%\PantheonWidget (or set seats_file in settings.json), sign in to GitHub CLI, or set PANTHEON_REGISTRY_DIR.'
            }
            return $state
        }
        $state.registryStatus = if ($script:PantheonRegistryStatus) { $script:PantheonRegistryStatus } else { 'ok' }
        $state.registryMessage = if ($script:PantheonRegistryMessage) { $script:PantheonRegistryMessage } else { '' }
        $endpoints = Get-PantheonEndpoints $folder
        $file = Join-Path $folder 'seat-readings.json'
        $previous = Read-PantheonCache $file
        if (-not $endpoints.olympus.ok) {
            $state.status = 'error'
            $state.message = $endpoints.olympus.error
            $readings = @()
        } else {
            try { $readings = @(Get-PantheonReadings $token $endpoints.olympus.url) }
            catch {
                Write-PantheonWarn 'olympus' $_
                if (Test-PantheonRefused $_) {
                    $state.status = 'unauthorized'; $state.message = 'Olympus refused the token. Add a current read-only token with olympus.read access.'
                } else {
                    $state.status = 'error'; $state.message = 'Olympus readings unavailable. Check the connection, then refresh.'
                }
                $readings = @()
            }
        }
        $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        $state.seats = @(Get-PantheonRows $seats $readings $previous.seats $now ($state.status -ne 'ok'))
        if ($state.status -eq 'ok') { Write-PantheonCache $file @{ seats=$state.seats } }
        try { $scores = Get-PantheonScoreState $folder $Refresh $now $endpoints.dashboard }
        catch { Write-PantheonWarn 'scores' $_; $scores = @{ status='unavailable'; message='Scores for today are unavailable right now.'; byId=@{} } }
        $state.scoresStatus = $scores.status
        $state.scoresMessage = $scores.message
        # Both Antigravity pool rows belong to one seat, so they share its score.
        foreach ($row in $state.seats) { $row | Add-Member -NotePropertyName score -NotePropertyValue $scores.byId[[string]$row.seatId] -Force }
        return $state
    } finally {
        Write-PantheonCollectorHeartbeat $folder
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    $ErrorActionPreference = 'Stop'
    try { $snapshot = Get-PantheonSnapshot $Force.IsPresent }
    catch { $snapshot = @{schema_version=1; status='error'; message='Pantheon could not load the seat readings. Try refreshing.'; seats=@()} }
    $json = ConvertTo-Json -InputObject $snapshot -Depth 9 -Compress
    $bytes = [Text.Encoding]::UTF8.GetBytes($json + [char]10)
    $stdout = [Console]::OpenStandardOutput()
    $stdout.Write($bytes, 0, $bytes.Length)
    $stdout.Flush()
}
