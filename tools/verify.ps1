# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
<#
.SYNOPSIS
    The repo's 1 verify command, the same as CI: tests\run-tests.ps1, then the PSScriptAnalyzer gate (tools\lint.ps1), then the privacy check (tools\privacy-check.sh).
.DESCRIPTION
    Run it in Windows PowerShell 5.1 (the tests need WPF):
        powershell -NoProfile -ExecutionPolicy Bypass -File tools\verify.ps1
    Lint needs the PSScriptAnalyzer module (Install-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -Scope CurrentUser);
    without it lint is skipped with a warning locally and fails in CI. Prints 1 final PASS or FAIL line.
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$ps = Join-Path $PSHOME 'powershell.exe'
$fail = 0
function Invoke-VerifyStep {
    param([string]$Exe, [string[]]$StepArgs, [string]$Label)
    try {
        $global:LASTEXITCODE = 0
        & $Exe @StepArgs
        if (-not $? -or $LASTEXITCODE -ne 0) { return $false }
        return $true
    } catch {
        Write-Host ("FAIL {0}: {1}" -f $Label, $_.Exception.Message)
        return $false
    }
}
if (-not (Invoke-VerifyStep $ps @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $root 'tests\run-tests.ps1')) 'tests')) { $fail++ }
if (Get-Module -ListAvailable PSScriptAnalyzer) {
    if (-not (Invoke-VerifyStep $ps @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $root 'tools\lint.ps1')) 'lint')) { $fail++ }
} elseif ($env:CI) {
    Write-Host 'FAIL PSScriptAnalyzer is not installed'
    $fail++
} else {
    Write-Host 'WARN lint skipped: PSScriptAnalyzer is not installed (Install-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -Scope CurrentUser)'
}
# Privacy check: no tokens, Windows user folders or (with AIW_PRIVATE_WORDS set) private names in tracked files. Needs sh (Git for Windows).
$shCmd = Get-Command sh -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
$sh = if ($shCmd) { $shCmd.Source } else { $null }
if (-not $sh) { foreach ($c in @("$env:ProgramFiles\Git\bin\sh.exe", "${env:ProgramFiles(x86)}\Git\bin\sh.exe")) { if (Test-Path -LiteralPath $c) { $sh = $c; break } } }
if ($sh) {
    if (-not (Invoke-VerifyStep $sh @((Join-Path $root 'tools/privacy-check.sh')) 'privacy check')) { $fail++ }
} elseif ($env:CI) {
    Write-Host 'FAIL privacy check needs sh'
    $fail++
} else {
    Write-Host 'WARN privacy check skipped: sh (Git for Windows) not found'
}
if ($fail -gt 0) { Write-Host 'FAIL verify'; exit 1 }
Write-Host 'PASS verify'
