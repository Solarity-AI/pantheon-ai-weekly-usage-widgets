# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
<#
.SYNOPSIS
    Keeps the Pantheon widget's shared parts in step, then checks every script.
.DESCRIPTION
    pantheon-widget\pantheon-widget.ps1 embeds the shared top strip (shared\WidgetStrip.cs, the same file in every
    Solarity widget repo) between its "# >>> WidgetStrip.cs" and "# <<< WidgetStrip.cs" markers: this regenerates
    that block. The release updater shared\widget-release-update.ps1 is copied byte for byte into pantheon-widget\,
    so the installer can turn on the hourly release check.
    Every .ps1 file must be UTF-8 with BOM: Windows PowerShell 5.1 misreads non-ASCII text without it. The updater
    and its test are kept byte for byte as in the other repos, without a BOM: they must stay pure ASCII.
    -Check changes nothing and fails if any generated part is out of date (CI runs it).
#>
param([switch]$Check)
$ErrorActionPreference = 'Stop'
$root   = Split-Path -Parent $PSScriptRoot
$bom    = New-Object Text.UTF8Encoding($true)
$widgetPath = Join-Path $root 'pantheon-widget\pantheon-widget.ps1'

$stale = @()
$src = [IO.File]::ReadAllText($widgetPath)
$cs = [IO.File]::ReadAllText((Join-Path $root 'shared\WidgetStrip.cs')).Replace("`r`n", "`n").TrimEnd("`n")
if ($cs -match "(?m)^'@") { throw "shared\WidgetStrip.cs has a line starting with '@, which would end the here-string" }
$stripRe = [regex]'(?s)    # >>> WidgetStrip\.cs[^
]*
.*?    # <<< WidgetStrip\.cs'
if (-not $stripRe.IsMatch($src)) { throw 'WidgetStrip.cs block not found in pantheon-widget.ps1' }
$stripBlock = "    # >>> WidgetStrip.cs (generated from shared\WidgetStrip.cs by tools\sync.ps1: edit it there)`n" +
    "    if (-not ('SolarityWidgets.Strip' -as [type])) {`n        Add-CompiledType @'`n" + $cs + "`n'@`n    }`n    # <<< WidgetStrip.cs"
$want = $stripRe.Replace($src, $stripBlock.Replace('$', '$$'), 1)
if ($want -cne $src) {
    if ($Check) { $stale += 'pantheon-widget\pantheon-widget.ps1 (WidgetStrip.cs block)' }
    else { [IO.File]::WriteAllText($widgetPath, $want, $bom); 'generated the WidgetStrip.cs block in pantheon-widget.ps1' }
}

# The release updater: byte for byte (no BOM, line endings as they are) in the widget folder.
$updaterName = 'widget-release-update.ps1'
$updater = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $root "shared\$updaterName")))
foreach ($w in @('pantheon-widget')) {
    $path = Join-Path $root "$w\$updaterName"
    $current = $(if (Test-Path -LiteralPath $path) { [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) } else { $null })
    if ($current -cne $updater) {
        if ($Check) { $stale += "$w\$updaterName" }
        else { [IO.File]::WriteAllBytes($path, [Convert]::FromBase64String($updater)); "generated $w\$updaterName" }
    }
}
$noBom = @($updaterName, 'widget-release-update-test.ps1')   # shared with the other repos byte for byte: ASCII only

$failed = @()
$strict = New-Object Text.UTF8Encoding($false, $true)
foreach ($f in Get-ChildItem -Path $root -Recurse -Filter *.ps1 | Where-Object { $_.FullName.Substring($root.Length) -notmatch '^[\\/](\.git|dist|node_modules)[\\/]' }) {
    $bytes = [IO.File]::ReadAllBytes($f.FullName)
    if ($noBom -contains $f.Name) {
        foreach ($b in $bytes) { if ($b -gt 127) { $failed += "$($f.Name): non-ASCII text, which needs a UTF-8 BOM (keep this shared file ASCII)"; break } }
    } elseif (-not ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)) {
        if ($Check) { $failed += "$($f.Name): no UTF-8 BOM" }
        else {
            try {
                $decoded = $strict.GetString($bytes)
                [IO.File]::WriteAllText($f.FullName, $decoded, $bom)
                "BOM added: $($f.Name)"
            } catch {
                $failed += "$($f.FullName.Substring($root.Length + 1)): not valid UTF-8 ($($_.Exception.GetBaseException().Message))"
                continue
            }
        }
    }
    $t = $null; $e = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$t, [ref]$e)
    foreach ($x in @($e)) { $failed += "$($f.Name) line $($x.Extent.StartLineNumber): $($x.Message)" }
}
# Every text file must be valid UTF-8 (#608): AGENTS.md carried a broken byte (0xC2 before a plain space instead of a
# no-break space) from #560 on, which every reader and agent saw as "AIÂ Usage" or a replacement character.
$textExt = @('.md', '.ps1', '.psd1', '.cs', '.sh', '.yml', '.yaml', '.html', '.css', '.js', '.json', '.txt', '.cmd', '.cff', '.xml', '.svg')
$textNames = @('.editorconfig', '.gitattributes')
foreach ($f in Get-ChildItem -Path $root -Recurse -File | Where-Object { ($textExt -contains $_.Extension.ToLowerInvariant() -or $textNames -contains $_.Name) -and $_.FullName.Substring($root.Length) -notmatch '^[\\/](\.git|dist|node_modules)[\\/]' }) {
    try { [void]$strict.GetString([IO.File]::ReadAllBytes($f.FullName)) }
    catch { $failed += "$($f.FullName.Substring($root.Length + 1)): not valid UTF-8 ($($_.Exception.GetBaseException().Message))" }
}
$ecPath = Join-Path $root '.editorconfig'
if (Test-Path -LiteralPath $ecPath) {
    $ecText = [IO.File]::ReadAllText($ecPath)
    if ($ecText -notmatch '(?ms)^\[\*\.ps1\]\s*\r?\n(?:[^\[]*\r?\n)*?charset\s*=\s*utf-8-bom\b') {
        $failed += '.editorconfig: missing charset = utf-8-bom under [*.ps1]'
    }
    if ($ecText -notmatch '(?ms)^\[[^\]]*widget-release-update\.ps1[^\]]*\]\s*\r?\n(?:[^\[]*\r?\n)*?charset\s*=\s*utf-8\s*(?:\r?\n|$)') {
        $failed += '.editorconfig: missing charset = utf-8 override for no-BOM widget-release-update scripts'
    }
}
if ($stale.Count -gt 0) { $failed += "out of date (run tools\sync.ps1): $($stale -join ', ')" }
if ($failed.Count -gt 0) { $failed | ForEach-Object { Write-Host "FAIL $_" }; exit 1 }
'All scripts parse, have a UTF-8 BOM, every text file is valid UTF-8, and the generated parts are up to date.'
