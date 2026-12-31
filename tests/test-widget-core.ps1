# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
# SIMULATED tests for the widget core (pantheon-widget.ps1): its helper functions, settings, history, alerts, card
# layout, installer, watchdog, --render, --probe and start-up. Fixture data only; no network.
param([string]$Dir, [string]$Root, [string]$Filter = '')
$ErrorActionPreference = 'Stop'
$Widget = Join-Path $Dir 'pantheon-widget.ps1'
$utf8 = New-Object Text.UTF8Encoding($false)
if (Test-Path $Root) { Remove-Item $Root -Recurse -Force }
[void](New-Item -ItemType Directory -Path $Root -Force)
$results = New-Object System.Collections.ArrayList
$src1 = Get-Content $Widget -Raw
$filterPattern = if ([string]::IsNullOrWhiteSpace($Filter)) { '' } elseif ($Filter -match '[*?]') { $Filter } else { "*$Filter*" }
function Test-FilterMatch([string]$Name) { return (-not $filterPattern) -or ($Name -ilike $filterPattern) }
function Test-FilterMatchesAny([string[]]$Names) { if (-not $filterPattern) { return $true }; foreach ($n in $Names) { if ($n -ilike $filterPattern) { return $true } }; return $false }
function Check($name, [bool]$ok, $detail) { if (-not (Test-FilterMatch $name)) { return }; [void]$results.Add([pscustomobject]@{ Result = $(if ($ok) { 'PASS' } else { 'FAIL' }); Check = $name; Detail = "$detail" }) }
# A child process with its stderr merged into the output: under 'Stop', a 2>&1 native call's first stderr line would end this suite (#568).
function Invoke-Child([string]$Exe, [object[]]$ArgList) { $ErrorActionPreference = 'Continue'; & $Exe @ArgList 2>&1 }

# Widget functions loaded via AST only (widget is never run)
$tok = $null; $err = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Widget, [ref]$tok, [ref]$err)
$want = 'ConvertTo-UtcTime', 'ConvertTo-Unix', 'Get-Left', 'Test-QuotaPercentDecimal', 'Format-QuotaPercent', 'Format-Percent', 'Get-LevelKey', 'Format-Span', 'Get-ResetText', 'Format-LocalTime', 'Format-Rate',
    'Get-PaceInfo', 'Get-PaceView', 'Write-AtomicText', 'Get-PillFitHeight', 'New-History', 'Read-History', 'Add-HistorySample', 'ConvertTo-HistoryJson', 'Get-ClearX', 'Write-Log',
    'Format-Number', 'Format-Share', 'Format-Points', 'Test-Snoozed', 'Get-SnoozeUntil', 'Format-SnoozeEnd', 'Get-SameWindowSamples', 'Get-DailyBudget', 'Get-ChartGeometry', 'Get-Trend', 'Get-AlertsDue', 'ConvertTo-Settings', 'Add-WindowSample', 'Get-SpendValue', 'Format-DayTime', 'Format-ResetLine', 'Format-UsedShare', 'Get-PaceSummary', 'Get-WindowLabel', 'Invoke-Alerts', 'Get-BindingLimit',
    'Read-JsonFile', 'Write-FlushedText', 'Save-CorruptCopy', 'Test-InBackoff', 'Test-CollectorBusy', 'Read-AlertsSent', 'Test-AlertSent', 'Get-ClampedPosition', 'Format-AlertAt', 'Get-IdleSessionSummary',
    'Format-ResetWhen', 'Get-CardLayout', 'Get-ContrastRatio', 'Get-AccentText', 'Get-LimitRowModel', 'Get-HeaderTint', 'Format-Age', 'Format-Credits', 'Add-CompiledType', 'Get-UsagePageUrl'
$script:AppDir = $Root; $script:LogPath = Join-Path $Root 'widget.log'; $script:HistoryDays = 15; $script:AnchorGapPx = 8; $script:Inv = [Globalization.CultureInfo]::InvariantCulture
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $want -contains $n.Name }, $true)) { . ([scriptblock]::Create($f.Extent.Text)) }
foreach ($a2 in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -in '$script:PillXaml', '$script:CardXaml', '$script:Thresholds' }, $true)) { . ([scriptblock]::Create($a2.Extent.Text)) }
Add-Type -AssemblyName PresentationFramework
foreach ($nm in 'PillXaml', 'CardXaml') {
    $xml = (Get-Variable -Scope Script -Name $nm).Value
    try { $d0 = New-Object Xml.XmlDocument; $d0.LoadXml($xml); $w = [Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader ([xml]$xml))); Check "$nm XML + WPF load" ($w.Title -like 'Usage*') $w.Title } catch { Check "$nm XML + WPF load" $false $_.Exception.Message }
}
# A write that fails part way (a full disk) must not leave its temp file behind: New-Object is stood in for by a
# stream that creates the file and then throws on Write.
$ft = Join-Path $Root 'fail.json.1.tmp'
function New-Object { if ([string]$args[0] -ne 'IO.FileStream') { return Microsoft.PowerShell.Utility\New-Object @args }; [void][IO.File]::Create($ft).Dispose(); $s = [pscustomobject]@{}; $s | Add-Member ScriptMethod Write { throw 'disk full' }; $s | Add-Member ScriptMethod Flush { }; $s | Add-Member ScriptMethod Dispose { }; $s }
$threw = $false; try { Write-FlushedText $ft 'x' } catch { $threw = $true }
Remove-Item function:New-Object
Check 'Write-FlushedText: a failed write throws and deletes its temp file' ($threw -and -not (Test-Path -LiteralPath $ft)) "threw=$threw exists=$(Test-Path -LiteralPath $ft)"
# QA-02: pace lines and alerts use the card's 24-hour time with English day names, whatever the Windows format.
$culture0 = [Threading.Thread]::CurrentThread.CurrentCulture
try {
    $nowL = [DateTime]::Now.Date.AddHours(9)
    $tomorrow2pm = $nowL.Date.AddDays(1).AddHours(14).ToUniversalTime()
    $later = $nowL.Date.AddDays(3).AddHours(14).ToUniversalTime()
    $times = foreach ($c in 'en-US', 'de-DE') {
        [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::new($c)
        Format-LocalTime $tomorrow2pm $nowL.ToUniversalTime()
        Format-LocalTime $later $nowL.ToUniversalTime()
    }
} finally { [Threading.Thread]::CurrentThread.CurrentCulture = $culture0 }
$day3 = $nowL.Date.AddDays(3).ToString('ddd', [Globalization.CultureInfo]::InvariantCulture)
Check 'TC-437 Format-LocalTime: 24-hour time and English day names in every Windows format' (
    ($times -join '|') -eq "tomorrow 14:00|$day3 14:00|tomorrow 14:00|$day3 14:00") ($times -join '|')
# Format-Age: the card's "(5m ago)" after the source line
$n0 = '2026-11-12T12:00:00Z'
$ages = @((Format-Age '2026-11-12T11:59:30Z' $n0), (Format-Age '2026-11-12T11:55:00Z' $n0), (Format-Age '2026-11-12T09:57:00Z' $n0), (Format-Age '2026-11-09T11:00:00Z' $n0), (Format-Age $null $n0))
Check 'Format-Age: just now, minutes, hours and minutes, days, unknown' (($ages -join '|') -eq 'just now|5m ago|2h 3m ago|3d ago|unknown time') ($ages -join '|')
# Format-Credits: whole balances without decimals, others with 2, in the user's number format
$c0 = [Threading.Thread]::CurrentThread.CurrentCulture
try {
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('en-US')
    $cr = @((Format-Credits 5), (Format-Credits 5.004), (Format-Credits 12.5), (Format-Credits 62500))
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('de-DE')
    $cr += Format-Credits 12.5
} finally { [Threading.Thread]::CurrentThread.CurrentCulture = $c0 }
Check 'Format-Credits: 5, 5, 12.50, 62,500, de-DE 12,50, null for none' (($cr -join '|') -eq '5|5|12.50|62,500|12,50' -and $null -eq (Format-Credits $null)) ($cr -join '|')
# Regression: settings saved twice must persist the second value (File.Replace / $null bug)
$sf = Join-Path $Root 'settings.json'
Write-AtomicText $sf '{"x":1}'; Write-AtomicText $sf '{"x":2}'; Write-AtomicText $sf '{"x":3}'
Check 'Write-AtomicText: 3rd save persisted, no .tmp' (([IO.File]::ReadAllText($sf)) -eq '{"x":3}' -and @(Get-ChildItem $Root -Filter 'settings.json.*.tmp').Count -eq 0) ([IO.File]::ReadAllText($sf))
Check 'Pill fits 40px taskbar @125% (<=38px)' ((Get-PillFitHeight 40 1.25) * 1.25 -le 38 -and (Get-PillFitHeight 40 1.25) -ge 24) (Get-PillFitHeight 40 1.25)
Check 'Pill stays 34 DIP (the System Stats pill) on 48px taskbar @100%' ((Get-PillFitHeight 48 1.0) -eq 34) ''
Check 'Pill stays 34 DIP on 60px taskbar @125%' ((Get-PillFitHeight 60 1.25) -eq 34) ''
# install.ps1 reads install-last.log while the task's transcript still holds it open for writing
$iAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $Dir 'install.ps1'), [ref]$null, [ref]$null)
$iAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Read-SharedText' }, $true) | ForEach-Object { . ([scriptblock]::Create($_.Extent.Text)) }
$openLog = Join-Path $env:TEMP ('rs-' + [Guid]::NewGuid().ToString('N') + '.log')
$fsHold = New-Object IO.FileStream($openLog, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::Read)
$bytes = [Text.Encoding]::UTF8.GetBytes("INSTALLER-EXIT:0`r`n"); $fsHold.Write($bytes, 0, $bytes.Length); $fsHold.Flush()
$rsText = Read-SharedText $openLog
$fsHold.Dispose(); Remove-Item -LiteralPath $openLog -Force
Check 'installer reads its log while the transcript holds it open' ($rsText -match 'INSTALLER-EXIT:0') $rsText
$uAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $Dir 'uninstall.ps1'), [ref]$null, [ref]$null)
$uReadFn = @($uAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Read-SharedText' }, $true))
$uSrc = [IO.File]::ReadAllText((Join-Path $Dir 'uninstall.ps1'))
$uRsText = ''
if ($uReadFn.Count -gt 0) {
    . ([scriptblock]::Create($uReadFn[0].Extent.Text))
    $openULog = Join-Path $env:TEMP ('rsu-' + [Guid]::NewGuid().ToString('N') + '.log')
    $fsU = New-Object IO.FileStream($openULog, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::Read)
    $uBytes = [Text.Encoding]::UTF8.GetBytes("UNINSTALLER-EXIT:0`r`n"); $fsU.Write($uBytes, 0, $uBytes.Length); $fsU.Flush()
    $uRsText = Read-SharedText $openULog
    $fsU.Dispose(); Remove-Item -LiteralPath $openULog -Force
}
Check 'uninstaller reads its log with Read-SharedText while the transcript holds it open' (
    $uReadFn.Count -gt 0 -and $uRsText -match 'UNINSTALLER-EXIT:0' -and
    $uSrc -notmatch 'ReadAll(Text|Lines)\s*\(\s*\$log\s*\)') "fn=$($uReadFn.Count) text=$uRsText"
# Installer rollback: the functions run in a scratch folder (the installer itself is never run).
$iAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Backup-PreviousInstall', 'Restore-PreviousInstall', 'Remove-PreviousInstall' }, $true) | ForEach-Object { . ([scriptblock]::Create($_.Extent.Text)) }
$rbDir = Join-Path $Root 'rollback'; [void](New-Item -ItemType Directory -Path $rbDir -Force)
$rbFiles = @('a.ps1', 'b.ps1', 'new.ps1')
[IO.File]::WriteAllText((Join-Path $rbDir 'a.ps1'), 'old a'); [IO.File]::WriteAllText((Join-Path $rbDir 'b.ps1'), 'old b'); [IO.File]::WriteAllText((Join-Path $rbDir 'b.ps1.old'), 'stale')
$rbKept = @(Backup-PreviousInstall $rbDir $rbFiles)
Check 'rollback: the installed files are kept as .old (a stale .old replaced), a file not installed yet is not' ($rbKept.Count -eq 2 -and $rbKept -contains 'a.ps1' -and [IO.File]::ReadAllText((Join-Path $rbDir 'b.ps1.old')) -eq 'old b' -and -not (Test-Path -LiteralPath (Join-Path $rbDir 'new.ps1.old'))) ($rbKept -join ',')
foreach ($f in $rbFiles) { [IO.File]::WriteAllText((Join-Path $rbDir $f), "new $f") }
$rbOk = Restore-PreviousInstall $rbDir $rbFiles $rbKept
Check 'rollback: a failed update puts the previous files back and removes the file it added' ($rbOk -and [IO.File]::ReadAllText((Join-Path $rbDir 'a.ps1')) -eq 'old a' -and [IO.File]::ReadAllText((Join-Path $rbDir 'b.ps1')) -eq 'old b' -and -not (Test-Path -LiteralPath (Join-Path $rbDir 'new.ps1')) -and @(Get-ChildItem -LiteralPath $rbDir -Filter '*.old').Count -eq 0) ((Get-ChildItem -LiteralPath $rbDir).Name -join ',')
$rbKept = @(Backup-PreviousInstall $rbDir $rbFiles)
foreach ($f in $rbFiles) { [IO.File]::WriteAllText((Join-Path $rbDir $f), "new $f") }
Remove-PreviousInstall $rbDir $rbFiles
Check 'rollback: an update that started keeps the new files and removes every .old' ([IO.File]::ReadAllText((Join-Path $rbDir 'a.ps1')) -eq 'new a.ps1' -and (Test-Path -LiteralPath (Join-Path $rbDir 'new.ps1')) -and @(Get-ChildItem -LiteralPath $rbDir -Filter '*.old').Count -eq 0) ''
$rbFirst = Join-Path $Root 'rollback-first'; [void](New-Item -ItemType Directory -Path $rbFirst -Force)
Check 'rollback: a first install keeps nothing, so there is nothing to roll back to' (@(Backup-PreviousInstall $rbFirst $rbFiles).Count -eq 0) ''
$iSrc = [IO.File]::ReadAllText((Join-Path $Dir 'install.ps1'))
Check 'rollback (source check): kept before the copy, undone by every failure after it, dropped once the new widget runs' ($iSrc -match '(?s)Backup-PreviousInstall \$InstallDir \$Package.*foreach \(\$f in \$Package\) \{\s+\$src = Join-Path \$SourceDir \$f\s+\$dst' -and $iSrc -match "(?s)function Stop-Install \{.*?Undo-Install.*?Exit-Install 1" -and $iSrc -match 'trap \{ Stop-Install' -and $iSrc -match "(?s)did not stay running.*Remove-PreviousInstall \`$InstallDir \`$Package" -and $iSrc.Contains("'Your previous version was put back and restarted.'")) ''
# Release updates: install.ps1 turns on the hourly release check only after a good install; uninstall.ps1 turns it off.
# The functions run with a scratch updater folder and no Task Scheduler change (the installer itself is never run).
$ruHome = Join-Path $Root 'release-updates'
$ruSave = @($env:SOLARITY_WIDGET_UPDATE_HOME, $env:SOLARITY_WIDGET_UPDATE_NO_TASK)
$env:SOLARITY_WIDGET_UPDATE_HOME = $ruHome; $env:SOLARITY_WIDGET_UPDATE_NO_TASK = '1'
$ruLines = New-Object System.Collections.ArrayList
try {
    $iAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Register-ReleaseUpdate' }, $true) | ForEach-Object { . ([scriptblock]::Create($_.Extent.Text)) }
    $uAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $Dir 'uninstall.ps1'), [ref]$null, [ref]$null)
    $uAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Unregister-ReleaseUpdate' }, $true) | ForEach-Object { . ([scriptblock]::Create($_.Extent.Text)) }
    function Write-Ok { param([string]$Text) [void]$ruLines.Add("OK $Text") }
    function Write-Note { param([string]$Text) [void]$ruLines.Add("NOTE $Text") }
    function Say { param([string]$Text) [void]$ruLines.Add($Text) }
    $script:PsExe = Join-Path $PSHOME 'powershell.exe'   # read by the installer's functions
    $SourceDir = $Dir   # as from the unzipped release: the updater sits next to install.ps1
    Register-ReleaseUpdate
    $ruCfgPath = Join-Path $ruHome 'pantheon-usage-widget\config.json'
    $ruCfg = $(if (Test-Path -LiteralPath $ruCfgPath) { Get-Content -LiteralPath $ruCfgPath -Raw | ConvertFrom-Json })
    $ruVer = [regex]::Match([IO.File]::ReadAllText($Widget), "(?m)^\`$script:Version\s*=\s*'([0-9.]+)'").Groups[1].Value
    Check 'release updates: a good install registers the hourly check with this widget''s release values and version' ($null -ne $ruCfg -and $ruCfg.widget -eq 'Pantheon usage widget' -and $ruCfg.repo -eq 'Solarity-AI/pantheon-ai-weekly-usage-widgets' -and $ruCfg.asset -eq 'ai-usage-taskbar-widgets.zip' -and $ruCfg.installer -eq 'pantheon-widget\install.ps1' -and $ruCfg.version -eq $ruVer -and (Test-Path -LiteralPath (Join-Path $ruHome 'pantheon-usage-widget\widget-release-update.ps1')) -and ($ruLines -join ' ') -match '^OK Hourly release check is on') "$($ruLines -join ' | ') version=$($ruCfg.version) want=$ruVer"
    $ruBad = Join-Path $Root 'release-bad'; [void](New-Item -ItemType Directory -Path $ruBad -Force)
    [IO.File]::WriteAllText((Join-Path $ruBad 'widget-release-update.ps1'), "[Console]::Error.WriteLine('task refused'); exit 1")
    $SourceDir = $ruBad; $ruLines.Clear(); $ruThrew = ''
    try { Register-ReleaseUpdate } catch { $ruThrew = $_.Exception.Message }
    Check 'release updates: a failed -Register (stderr, exit 1) is a note, never a failed install' (-not $ruThrew -and ($ruLines -join ' ') -match '^NOTE Hourly release check not turned on \(exit 1\): task refused') "$ruThrew $($ruLines -join ' | ')"
    $SourceDir = Join-Path $Root 'release-none'; [void](New-Item -ItemType Directory -Path $SourceDir -Force); $ruLines.Clear()
    Register-ReleaseUpdate
    Check 'release updates: no updater next to install.ps1 is a note' (($ruLines -join ' ') -match '^NOTE .*widget-release-update\.ps1 is missing') ($ruLines -join ' | ')
    $ruLines.Clear()
    Unregister-ReleaseUpdate 'Pantheon usage widget'
    Check 'release updates: uninstall removes the hourly check and its folder' (-not (Test-Path -LiteralPath (Join-Path $ruHome 'pantheon-usage-widget')) -and ($ruLines -join ' ') -match 'OK   Removed the hourly release check') ($ruLines -join ' | ')
    $ruLines.Clear()
    Unregister-ReleaseUpdate 'Pantheon usage widget'   # no updater copy left: the task goes by name (skipped under NO_TASK)
    Check 'release updates: uninstall with no updater copy left still succeeds' (($ruLines -join ' ') -match 'OK   Removed the hourly release check') ($ruLines -join ' | ')
} finally {
    $env:SOLARITY_WIDGET_UPDATE_HOME = $ruSave[0]; $env:SOLARITY_WIDGET_UPDATE_NO_TASK = $ruSave[1]
    Remove-Item function:Write-Ok, function:Write-Note, function:Say -ErrorAction SilentlyContinue
}
$ruCall = [regex]::Matches($iSrc, '(?m)^Register-ReleaseUpdate\s*$')
$ruAt = $(if ($ruCall.Count -eq 1) { $ruCall[0].Index } else { -1 })
Check 'release updates (source check): -Register runs once, outside the sandbox, after the new widget passed and before the final exit 0' ($ruAt -gt $iSrc.IndexOf('exit (Invoke-OutsideSandbox)') -and $ruAt -gt $iSrc.IndexOf('Remove-PreviousInstall $InstallDir $Package; $script:Kept = $null') -and $ruAt -gt $iSrc.LastIndexOf('Stop-Install (') -and $ruAt -lt $iSrc.LastIndexOf('Exit-Install 0') -and $iSrc.IndexOf('Remove-PreviousInstall $InstallDir $Package; $script:Kept = $null') -gt 0) "calls=$($ruCall.Count)"
$unRu = [IO.File]::ReadAllText((Join-Path $Dir 'uninstall.ps1'))
$unAt = $unRu.IndexOf("`nUnregister-ReleaseUpdate 'Pantheon usage widget'")
Check 'release updates (source check): uninstall turns the check off outside the sandbox, before deleting the files' ($unAt -gt $unRu.IndexOf('exit $code') -and $unAt -lt $unRu.IndexOf('# 3) files') -and $unRu.IndexOf('exit $code') -gt 0) "at=$unAt"
# The shared top strip (shared\WidgetStrip.cs): embedded verbatim, compiles, 40 DIP at the top of the primary monitor
Check 'Pill fits the 50px top strip @125% (<=48px)' ((Get-PillFitHeight 50 1.25) * 1.25 -le 48 -and (Get-PillFitHeight 50 1.25) -ge 24) (Get-PillFitHeight 50 1.25)
$stripCs = [IO.File]::ReadAllText((Join-Path (Split-Path $Dir) 'shared\WidgetStrip.cs')).Replace("`r`n", "`n").TrimEnd("`n")
$widgetSrc = [IO.File]::ReadAllText($Widget).Replace("`r`n", "`n")
Check 'WidgetStrip.cs embedded verbatim in the widget' ($widgetSrc.Contains("Add-CompiledType @'`n" + $stripCs + "`n'@")) 'run tools\sync.ps1'
# #568: the compiler's temporary .dll can vanish before Add-Type loads it ("Could not find file ...\Temp\x\x.dll");
# Add-CompiledType compiles again, while a real compile error still fails at once.
$script:CtCalls = 0; $script:CtFail = 1
function Add-Type { param($TypeDefinition, $ErrorAction) [void]$TypeDefinition; [void]$ErrorAction; $script:CtCalls++; if ($script:CtCalls -le $script:CtFail) { throw (New-Object IO.FileNotFoundException "Could not find file 'C:\Temp\ab12\ab12.dll'.") } }
$ctErr = ''; try { Add-CompiledType 'public class X {}' -WaitMs 1 } catch { $ctErr = $_.Exception.Message }
Check '#568: a vanished compiler .dll is compiled again and succeeds' ($ctErr -eq '' -and $script:CtCalls -eq 2) "calls=$($script:CtCalls) err=$ctErr"
$script:CtCalls = 0; $script:CtFail = 99; $ctErr = ''; try { Add-CompiledType 'public class X {}' -WaitMs 1 } catch { $ctErr = $_.Exception.Message }
Check '#568: a .dll that keeps vanishing fails after 3 tries with the real error' ($script:CtCalls -eq 3 -and $ctErr -match 'Could not find file') "calls=$($script:CtCalls) err=$ctErr"
function Add-Type { param($TypeDefinition, $ErrorAction) [void]$TypeDefinition; [void]$ErrorAction; $script:CtCalls++; throw 'Cannot add type. Compilation errors occurred.' }
$script:CtCalls = 0; $ctErr = ''; try { Add-CompiledType 'public class X {' -WaitMs 1 } catch { $ctErr = $_.Exception.Message }
Check '#568: a compile error is not retried' ($script:CtCalls -eq 1 -and $ctErr -match 'Compilation errors') "calls=$($script:CtCalls) err=$ctErr"
Remove-Item function:Add-Type
# Guard: every C# compile in the widget and the installer goes through Add-CompiledType.
foreach ($ctFile in @($Widget, (Join-Path $Dir 'install.ps1'))) {
    $ctAst = [System.Management.Automation.Language.Parser]::ParseFile($ctFile, [ref]$null, [ref]$null)
    $ctBare = @($ctAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Add-Type' -and $n.Extent.Text -match '-TypeDefinition' }, $true) | Where-Object {
        $p = $_.Parent; while ($p -and -not ($p -is [System.Management.Automation.Language.FunctionDefinitionAst])) { $p = $p.Parent }; -not $p -or $p.Name -ne 'Add-CompiledType' })
    Check "#568: $(Split-Path -Leaf $ctFile) compiles C# only through Add-CompiledType" ($ctBare.Count -eq 0) (($ctBare | ForEach-Object { "line $($_.Extent.StartLineNumber)" }) -join ', ')
}
# #568: a child that writes to stderr no longer ends the test run; its output and exit code still come back.
$icOut = (Invoke-Child powershell.exe @('-NoProfile', '-Command', '[Console]::Error.WriteLine(''child-stderr''); ''child-stdout''; exit 3')) | Out-String; $icExit = $LASTEXITCODE
Check '#568: a child writing to stderr returns its output and exit code without stopping the suite' ($icExit -eq 3 -and $icOut -match 'child-stderr' -and $icOut -match 'child-stdout') "exit=$icExit"
$icBare = @(foreach ($icFile in @((Join-Path $PSScriptRoot 'run-tests.ps1'), $PSCommandPath)) { Select-String -LiteralPath $icFile -Pattern '&\s*(\$ps|powershell\.exe)\b[^\r\n]*2>&1' | ForEach-Object { "$(Split-Path -Leaf $icFile):$($_.LineNumber)" } })
Check '#568: the test runners start child PowerShells only through Invoke-Child' ($icBare.Count -eq 0) ($icBare -join ', ')
if (-not ('SolarityWidgets.Strip' -as [type])) { Add-CompiledType $stripCs }
$mon = New-Object SolarityWidgets.Strip+RECT; $mon.Left = 0; $mon.Top = 0; $mon.Right = 1920; $mon.Bottom = 1200
$sw = [SolarityWidgets.Strip]::Wanted($mon, 120)
Check 'Strip is 40 DIP (50px @125%) across the top of the monitor' ($sw.Left -eq 0 -and $sw.Top -eq 0 -and $sw.Right -eq 1920 -and $sw.Bottom -eq 50) "$($sw.Left),$($sw.Top),$($sw.Right),$($sw.Bottom)"
$sw = [SolarityWidgets.Strip]::Wanted($mon, 96)
Check 'Strip is 40px @100%' ($sw.Bottom -eq 40) $sw.Bottom
Check 'Strip widget finds no strip window it did not create' ([SolarityWidgets.Strip]::Hosting -eq $false) ''
# Strip version 2: the strip's host places every pill (pure helpers only: nothing here touches a live strip or HKCU)
$sv = New-Object SolarityWidgets.Strip+RECT; $sv.Left = 0; $sv.Top = 0; $sv.Right = 3840; $sv.Bottom = 90
Check 'strip v4: version 4, gap 6 DIP (14 px on a 90 px strip at 225%, 6 px at 100%)' ([SolarityWidgets.Strip]::Version -eq 4 -and [SolarityWidgets.Strip]::Gap(90) -eq 14 -and [SolarityWidgets.Strip]::Gap(40) -eq 6) ''
$svAt = [SolarityWidgets.Strip]::Pack($sv, [int[]]@(200, 300, 100), [int[]]@(72, 72, 60))
Check 'strip v2: pills packed right to left from the strip''s right edge, 1 gap apart, centred vertically' (('{0},{1}|{2},{3}|{4},{5}' -f $svAt[0][0], $svAt[0][1], $svAt[1][0], $svAt[1][1], $svAt[2][0], $svAt[2][1]) -eq '3626,9|3312,9|3198,15') ''
$svDef = [SolarityWidgets.Strip]::ParseOrder($null); $svOwn = [SolarityWidgets.Strip]::ParseOrder(' CODEX, claude ,,codex,antigravity ')
Check 'strip v2: claude, codex, antigravity sit in that order right to left by default; a saved Order is trimmed, lower case, each id once' ([SolarityWidgets.Strip]::Rank('claude', $svDef) -lt [SolarityWidgets.Strip]::Rank('codex', $svDef) -and [SolarityWidgets.Strip]::Rank('codex', $svDef) -lt [SolarityWidgets.Strip]::Rank('antigravity', $svDef) -and [SolarityWidgets.Strip]::Rank('antigravity', $svDef) -lt $svDef.Length -and ($svOwn -join ',') -eq 'codex,claude,antigravity') ($svDef -join ',')
Check 'strip v2: a handle with no strip host is never managed' (-not [SolarityWidgets.Strip]::Managed([IntPtr]::Zero)) ''
Check 'strip v4: the usage pills keep their own size on the right; only the CI pill fills the strip' (-not [SolarityWidgets.Strip]::IsFill('claude') -and -not [SolarityWidgets.Strip]::IsFill('codex') -and -not [SolarityWidgets.Strip]::IsFill('antigravity') -and [SolarityWidgets.Strip]::IsFill('ci')) ''
Check 'strip v3: a screenshot overlay (Snipping Tool) never hides the strip, a full-screen app does' ([SolarityWidgets.Strip]::IsScreenshotProcess('SnippingTool') -and [SolarityWidgets.Strip]::IsScreenshotProcess('ScreenClippingHost') -and -not [SolarityWidgets.Strip]::IsScreenshotProcess('vlc')) ''
$now = [DateTime]::SpecifyKind([DateTime]'2026-11-12T12:00:00', 'Utc')
$pw = [pscustomobject]@{ used = 61; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z' }
Check 'Get-Left / Get-ResetText on Claude shape' ((Get-Left $pw) -eq 39 -and (Get-ResetText $pw.resets_at $now) -eq '3d 0h') ''

# ---- pace model (weekly window, half-way: 84 h elapsed, 84 h left)
$rU = ConvertTo-Unix ([DateTime]::SpecifyKind([DateTime]'2026-11-15T12:00:00', 'Utc'))
$nowP = [DateTime]::SpecifyKind([DateTime]'2026-11-12T00:00:00', 'Utc'); $nU = ConvertTo-Unix $nowP
$wk = [pscustomobject]@{ used = 60; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z' }
$p = Get-PaceInfo $wk @() $nowP
Check 'pace: even pace 50% by half-way, 10 points ahead' ([Math]::Abs($p.expected_used - 50) -lt 1e-9 -and [Math]::Abs($p.ahead_points - 10) -lt 1e-9) "$($p.expected_used) $($p.ahead_points)"
Check 'pace: average 60/84 %/h = 20% faster than even (100/168)' ($p.basis -eq 'average' -and [Math]::Abs($p.speed_pct - 20) -lt 1e-6) $p.speed_pct
Check 'pace: runs out in 56 h, 28 h before reset' ($p.runs_out -and [Math]::Abs($p.run_out_in_h - 56) -lt 1e-6 -and [Math]::Abs($p.spare_h - 28) -lt 1e-6) "$($p.run_out_in_h) $($p.spare_h)"
Check 'pace: budget 40/84 %/h to last' ([Math]::Abs($p.budget_rate - 40 / 84.0) -lt 1e-9) $p.budget_rate
$samples = @(@{ t = $nU - 4 * 3600; u = 56; r = $rU }, @{ t = $nU - 3600; u = 59.5; r = $rU }, @{ t = $nU - 5 * 3600; u = 10; r = $rU - 604800 }, @{ t = $nU - 604800; u = 45; r = $rU - 604800 })
$p = Get-PaceInfo $wk $samples $nowP
Check 'pace: recent rate from oldest same-window sample 2-6 h old (4 %/4 h)' ($p.basis -eq 'recent' -and [Math]::Abs($p.recent_rate - 1.0) -lt 1e-9 -and [Math]::Abs($p.recent_span_h - 4) -lt 1e-9) "$($p.recent_rate) $($p.recent_span_h)"
Check 'pace: forecast follows recent rate (out in 40 h)' ([Math]::Abs($p.run_out_in_h - 40) -lt 1e-6) $p.run_out_in_h
Check 'pace: last week at this point = 45%' ($p.prev_used -eq 45) $p.prev_used
$v = Get-PaceView $p $null $nowP
Check 'view: title says % faster, red when running out, pill hint' ($v.title -eq 'Pace: runs out 1d 20h before the reset' -and ($v.lines -join ' ') -match 'Speed right now: 68% faster than even\.' -and $v.level -eq 'red' -and $v.pill -eq 'out 1d 16h') "$($v.title) | $($v.level) | $($v.pill)"
Check 'view: lines cover used-vs-even, speed, run-out time, budget, last week' (($v.lines -join "`n") -match 'even pace would be 50% by now \(10 points more than even\)' -and ($v.lines -join ' ') -match 'Speed: 1\.0%/\u2060h over the last 4h 0m' -and ($v.lines -join ' ') -match 'you run out .* \(in 1d 16h\), 1d 20h before the reset' -and ($v.lines -join ' ') -match 'at most 0\.5%/\u2060h \(about 11% a day\)' -and ($v.lines -join ' ') -match 'Last week at this point: 45% used \(15 points less than now\)') ($v.lines -join ' || ')
# 1 point ahead of even and 1 point above last week read in the singular.
$onePoint = Get-PaceInfo ([pscustomobject]@{ used = 51; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z' }) @(@{ t = $nU - 604800; u = 50; r = $rU - 604800 }) $nowP
$onePointLines = (Get-PaceView $onePoint $null $nowP).lines -join ' '
Check 'TC-489 the pace breakdown says 1 point, not 1 points' ($onePointLines -match '\(1 point more than even\)' -and $onePointLines -match '\(1 point less than now\)' -and $onePointLines -notmatch '\b1 points') $onePointLines
$slow = Get-PaceInfo ([pscustomobject]@{ used = 10; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z' }) @() $nowP
$vs = Get-PaceView $slow $null $nowP
Check 'pace: slow user lasts until reset with ~80% left' (-not $slow.runs_out -and [Math]::Abs($slow.left_at_reset - 80) -lt 1e-6 -and $vs.title -eq 'Pace: 80% slower than even' -and $vs.level -eq 'green' -and $null -eq $vs.pill) "$($slow.left_at_reset) $($vs.title)"
$early = Get-PaceInfo ([pscustomobject]@{ used = 3; window_seconds = 604800; resets_at = '2026-11-18T23:30:00Z' }) @() $nowP
$fast = Get-PaceInfo ([pscustomobject]@{ used = 88; window_seconds = 604800; resets_at = '2026-11-17T12:00:00Z' }) @() $nowP
Check 'view: >=100% faster also shows the multiplier' (((Get-PaceView $fast $null $nowP).lines -join ' ') -match 'Speed right now: \d+% faster than even \(\d\.\d\u00D7\)\.') (Get-PaceView $fast $null $nowP).title
Check 'pace: first hour of the week -> too early to judge' ((Get-PaceView $early $null $nowP).title -eq 'Pace: too early to judge') (Get-PaceView $early $null $nowP).title
$lim = Get-PaceInfo ([pscustomobject]@{ used = 100; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z' }) @() $nowP
Check 'pace: limit reached view' ($lim.limited -and (Get-PaceView $lim $null $nowP).title -eq 'Limit reached') ''
Check 'pace: past reset or missing data -> no pace' ($null -eq (Get-PaceInfo ([pscustomobject]@{ used = 5; window_seconds = 604800; resets_at = '2026-11-01T00:00:00Z' }) @() $nowP) -and $null -eq (Get-PaceInfo ([pscustomobject]@{ used = $null; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z' }) @() $nowP)) ''
$ses = Get-PaceInfo ([pscustomobject]@{ used = 90; window_seconds = 18000; resets_at = '2026-11-12T02:00:00Z' }) @() $nowP
$vs2 = Get-PaceView $slow $ses $nowP
Check 'pace: 5-hour window running out in 20m is reported' ($ses.runs_out -and [Math]::Abs($ses.run_out_in_h - 1 / 3.0) -lt 1e-6 -and ($vs2.lines -join ' ') -match '5-hour window: 90% used; at this speed it runs out .* \(in 20m\)') ($vs2.lines -join ' || ')


# ---- card v3: pace box, reset lines, row labels
$dotc = [string][char]0x00B7
$sm = Get-PaceSummary $p $nowP
Check 'pace box: running out -> "Too fast" in red, run-out time, used and week gone' ($sm.status -eq 'Too fast' -and $sm.level -eq 'red' -and $sm.text -match "^At this rate it runs out \w{3} \d\d:\d\d $dotc 60% used, 50% of the week gone$" -and [Math]::Abs($sm.fill - 0.6) -lt 1e-9 -and [Math]::Abs($sm.marker - 0.5) -lt 1e-9) $sm.text
$ss = Get-PaceSummary $slow $nowP
Check 'pace box: lasting -> "On pace" and still the finish time at this rate (far off -> with the date)' ($ss.status -eq 'On pace' -and $ss.level -eq 'green' -and $ss.text -match "^At this rate it runs out \w{3} \d{1,2} \w{3}, \d\d:\d\d, after the reset $dotc 10% used, 50% of the week gone$") $ss.text
$cs = Get-PaceSummary (Get-PaceInfo ([pscustomobject]@{ used = 49; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z' }) @() $nowP) $nowP
Check 'pace box: cutting close -> finish time just after the reset (49/84 %/h -> 87.4 h)' ($cs.status -eq 'Cutting close' -and $cs.text -match "^At this rate it runs out \w{3} \d\d:\d\d, after the reset $dotc 49% used, 50% of the week gone$") $cs.text
$idle = Get-PaceInfo $wk @(@{ t = $nU - 4 * 3600; u = 60; r = $rU }) $nowP
Check 'pace box: no use in the last hours -> lasts until the reset, no fake time' ((Get-PaceSummary $idle $nowP).text -like 'No use lately, so it lasts until the reset*') (Get-PaceSummary $idle $nowP).text
$close = Get-PaceInfo ([pscustomobject]@{ used = 49; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z' }) @() $nowP
Check 'pace box: lasts with under 5% to spare -> "Cutting close" (amber)' ((Get-PaceSummary $close $nowP).status -eq 'Cutting close' -and (Get-PaceSummary $close $nowP).level -eq 'amber') (Get-PaceSummary $close $nowP).status
Check 'pace box: first hour -> "Too early to tell" (gray); limit -> "Limit reached" with reset' ((Get-PaceSummary $early $nowP).status -eq 'Too early to tell' -and (Get-PaceSummary $early $nowP).level -eq 'gray' -and (Get-PaceSummary $lim $nowP).status -eq 'Limit reached' -and (Get-PaceSummary $lim $nowP).text -match '^Resets ') ''
Check 'pace box: no pace -> no box' ($null -eq (Get-PaceSummary $null $nowP)) ''
# No 5-hour session running (no reset time, or it passed): the session box still shows, gray, with the share used.
$idleS = Get-IdleSessionSummary ([pscustomobject]@{ used = 0; left = 100; window_seconds = 18000; resets_at = $null }) $nowP
Check 'session box: no session running -> "No session" box, gray, 5-hour label' ($null -ne $idleS -and $idleS.status -eq 'No session' -and $idleS.level -eq 'gray' -and $idleS.label -eq 'Pace this 5-hour session' -and $idleS.text -like '0% used*next message') $(if ($idleS) { $idleS.text })
$pastS = Get-IdleSessionSummary ([pscustomobject]@{ used = 40; window_seconds = 18000; resets_at = $nowP.AddMinutes(-5).ToString('o') }) $nowP
Check 'session box: reset already passed -> "No session" box' ($null -ne $pastS -and $pastS.status -eq 'No session') ''
Check 'session box: a running session keeps its real pace (no idle box)' ($null -eq (Get-IdleSessionSummary ([pscustomobject]@{ used = 40; window_seconds = 18000; resets_at = $nowP.AddHours(2).ToString('o') }) $nowP) -and $null -eq (Get-IdleSessionSummary $null $nowP)) ''
$srcW = Get-Content -Raw -Encoding UTF8 $Widget
Check 'card falls back to the idle session box when the session has no pace' ($srcW -match 'Get-IdleSessionSummary \$d\.session') ''
Check 'pace box: weekly box is labelled for the week' ($sm.label -eq 'Pace this week') $sm.label
# 5-hour session box: 2.5 h of 5 gone, 90% used -> 36 %/h, runs out in 10/36 h (16.7 min), before the reset.
$sesP = Get-PaceInfo ([pscustomobject]@{ used = 90; window_seconds = 18000; resets_at = '2026-11-12T02:30:00Z' }) @() $nowP
$sesS = Get-PaceSummary $sesP $nowP
Check 'session box: "Too fast", labelled 5-hour session, run-out time, session gone' ($sesS.label -eq 'Pace this 5-hour session' -and $sesS.status -eq 'Too fast' -and $sesS.level -eq 'red' -and $sesP.runs_out -and [Math]::Abs($sesP.run_out_in_h - 10 / 36.0) -lt 1e-6 -and $sesS.text -match "^At this rate it runs out \w{3} \d\d:\d\d $dotc 90% used, 50% of the session gone$") "$($sesS.label) | $($sesS.text)"
$sesSlow = Get-PaceSummary (Get-PaceInfo ([pscustomobject]@{ used = 20; window_seconds = 18000; resets_at = '2026-11-12T02:30:00Z' }) @() $nowP) $nowP
Check 'session box: slow use -> "On pace" and still the finish time after the reset' ($sesSlow.status -eq 'On pace' -and $sesSlow.text -match "^At this rate it runs out \w{3} \d\d:\d\d, after the reset $dotc 20% used, 50% of the session gone$") $sesSlow.text
$rl = Format-ResetLine '2026-11-15T12:00:00Z' $now
$rlDay = ([DateTime]::SpecifyKind([DateTime]'2026-11-15T12:00:00', 'Utc')).ToLocalTime().ToString('ddd HH:mm', [Globalization.CultureInfo]::InvariantCulture)
Check 'reset line: local day name and time, "Resets Sun 12:00 · in 3d 0h" (no break inside the span)' ($rl -eq ("Resets $rlDay $dotc in 3d" + [char]0x00A0 + '0h')) $rl
$rwFar = Format-ResetWhen '2026-11-19T12:00:00Z' $now
Check 'reset time: day name within 6 days, day and date further out, empty if unknown' ((Format-ResetWhen '2026-11-15T12:00:00Z' $now) -eq $rlDay -and $rwFar -match '^\w{3} \d{1,2} \w{3}, \d\d:\d\d$' -and (Format-ResetWhen $null $now) -eq '') $rwFar

# ---- card size rule: all of the work area (physical px), wide and tall, fixed whatever the content; width and height
# in zoomed DIP (work area DIP / zoom 1.1), so the card draws 10% larger; 2 columns from 760 zoomed DIP
$cl1 = Get-CardLayout 1536 960 1536 872; $cl2 = Get-CardLayout 2560 1440 2560 1352
Check 'card size: laptop monitor 1536x960 (work area 1536x872) -> exactly 1536 x 872 at zoom 1.1, 2 columns, pace boxes stacked' ([Math]::Round($cl1.width * $cl1.zoom) -eq 1536 -and [Math]::Round($cl1.height * $cl1.zoom) -eq 872 -and $cl1.zoom -eq 1.1 -and $cl1.columns -eq 2 -and $cl1.column_width -eq 661 -and $cl1.pace_stacked -and $cl1.pace_details -and $cl1.chart_height -eq 170 -and $cl1.chart_min_height -eq 90) "$($cl1.width) x $($cl1.height) $($cl1.columns) $($cl1.column_width)"
Check 'card size: Dell monitor 2560x1440 (work area 2560x1352) -> exactly 2560 x 1352, pace boxes and limit rows side by side' ([Math]::Round($cl2.width * $cl2.zoom) -eq 2560 -and [Math]::Round($cl2.height * $cl2.zoom) -eq 1352 -and $cl2.columns -eq 2 -and $cl2.column_width -eq 1126 -and $cl2.chart_width -eq 1126 -and -not $cl2.pace_stacked -and $cl2.row_columns -eq 2 -and $cl2.pace_details -and $cl2.chart_height -eq 170) "$($cl2.width) x $($cl2.height) $($cl2.columns) $($cl2.column_width)"
$clFull = @(@(1024, 768), @(1280, 720), @(1366, 768), @(1920, 1080), @(3840, 2160) | Where-Object { $l = Get-CardLayout $_[0] $_[1] $_[0] ($_[1] - 88); [Math]::Round($l.width * $l.zoom) -ne $_[0] -or [Math]::Round($l.height * $l.zoom) -ne ($_[1] - 88) } | ForEach-Object { $_ -join 'x' })
Check 'card size: exactly the work area both ways on common screens, never negative' ($clFull.Count -eq 0 -and [Math]::Round((Get-CardLayout 40 400 40 400).width * 1.1) -eq 40 -and [Math]::Round((Get-CardLayout 1536 960 1536 700).height * 1.1) -eq 700 -and (Get-CardLayout 0 0 0 0).width -eq 0) "off=$($clFull -join ',')"
$cl225 = Get-CardLayout 3840 2400 3840 2190 2.25
Check 'card size: 3840x2190 work area at 225% -> 3840 x 2190 px' ([Math]::Round($cl225.width * $cl225.zoom * 2.25) -eq 3840 -and [Math]::Round($cl225.height * $cl225.zoom * 2.25) -eq 2190) "$($cl225.width) x $($cl225.height)"
Check 'card size: 2 columns from 760 zoomed DIP (836 DIP: 835 has 1, 837 has 2)' ((Get-CardLayout 835 1000 835 1000).columns -eq 1 -and (Get-CardLayout 837 1000 837 1000).columns -eq 2) ''
Check 'card zoom: the card is drawn zoom times larger (a LayoutTransform), the window is the zoomed card plus its 28 DIP margin' ($srcW -match '\$ui\.Card\.LayoutTransform = \$zt' -and $srcW -match '\$Window\.Width = \$Layout\.width \* \$Layout\.zoom \+ 28') ''
Check 'card fit: the chart is never shorter than 90 DIP' ($srcW -match 'if \(\$h -lt \$lay\.chart_min_height\) \{ \$ui\.ChartPanel\.Visibility = ''Collapsed'' \}') ''
Check 'card fit: fixed height (Card.Height, not a cap) and the chart grows into spare height' ($srcW -match '\$ui\.Card\.Height = \$Layout\.height' -and $srcW -match '\$step = \[Math\]::Floor\(-\$over \+ \[Math\]::Max\(0\.0, \$lr\)\)') ''
Check 'card: starts non-clickable in XAML and enables hit testing only for Pantheon' ($script:CardXaml -match 'IsHitTestVisible="False"' -and $srcW -match '(?s)if \(\$script:ProductKey -eq ''pantheon''\) \{[^}]*\$card\.IsHitTestVisible = \$true') ''

# ---- accent text: every product accent stays readable on both themes (>= 4.5:1), never pink
$acOk = $true; $acInfo = @()
foreach ($ac in '#D97757', '#6E7BF2', '#3FB68B') {
    foreach ($bg in @(@('#FF2A2A40', $true), @('#FF18182A', $true), @('#FFFFFFFF', $false), @('#FFEEF1F8', $false))) {
        $tx = Get-AccentText $ac $bg[0] $bg[1]
        $cr = Get-ContrastRatio $tx $bg[0]
        if ($cr -lt 4.5) { $acOk = $false }
        $acInfo += ('{0} on {1}: {2} {3:N2}' -f $ac, $bg[0], $tx, $cr)
    }
}
Check 'accent text: Claude, Codex and Antigravity accents >= 4.5:1 on dark and light cards' $acOk ($acInfo -join '; ')
# Section headers: a clearly coloured band, its text >= 4.5:1, and a red accent's tint turned orange (never pink).
$htOk = $true; $htInfo = @()
foreach ($ac in '#D97757', '#6E7BF2', '#3FB68B') {
    foreach ($bg in @(@('#FF2A2A40', $true, 0.18), @('#FFFFFFFF', $false, 0.28))) {
        $ht = Get-HeaderTint $ac $bg[0] $bg[2]
        $tx = Get-AccentText $ac $ht $bg[1] 4.6
        $cr = Get-ContrastRatio $tx $ht
        if ($cr -lt 4.5 -or $ht -eq $bg[0]) { $htOk = $false }
        $htInfo += ('{0} on {1}: tint {2}, text {3} {4:N2}' -f $ac, $bg[0], $ht, $tx, $cr)
    }
}
Check 'section headers: tinted band per accent, text >= 4.5:1 on dark and light' $htOk ($htInfo -join '; ')
$ctl = Get-HeaderTint '#D97757' '#FFFFFFFF' 0.28
$ctR = [Convert]::ToInt32($ctl.Substring(3, 2), 16); $ctG = [Convert]::ToInt32($ctl.Substring(5, 2), 16); $ctB = [Convert]::ToInt32($ctl.Substring(7, 2), 16)
Check 'section headers: the Claude tint is orange (red > green > blue), not pink' ($ctR -gt $ctG -and $ctG -gt $ctB -and ($ctG - $ctB) -ge 10) $ctl
Check 'chart: the reset label sits above the plot, not inside it' ($srcW -match 'ChartReset\.Text = ' -and $srcW -notmatch 'SetLeft\(\$rt') ''
Check 'contrast ratio: white on black is 21:1' ([Math]::Abs((Get-ContrastRatio '#FFFFFF' '#000000') - 21) -lt 1e-9) ''

# ---- limit rows: every per-model limit gets a row with its 24-hour change; nothing is cut
$lrS = @(@{ t = $nU - 20 * 3600; u = 10; r = $rU }, @{ t = $nU - 2 * 3600; u = 15; r = $rU })
$lr = Get-LimitRowModel "Weekly $dotc Opus" ([pscustomobject]@{ used = 21; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z' }) $lrS $nowP
Check 'limit row: label, "21% used", reset line and "+11 pts in 20h"' ($lr.used_text -eq '21% used' -and $lr.level -eq 'green' -and $lr.reset -like 'Resets *' -and $lr.trend -eq ('+11 pts in 20h' -replace ' in 20h', (' in ' + ((Format-Span 20) -replace ' ', [char]0x00A0)))) "$($lr.used_text) | $($lr.reset) | $($lr.trend)"
$lrFlat = Get-LimitRowModel 'x' ([pscustomobject]@{ used = 10.2; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z' }) @(@{ t = $nU - 23 * 3600; u = 10; r = $rU }) $nowP
$lrWhole = Get-LimitRowModel 'x' ([pscustomobject]@{ used = 99; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z'; whole_percent = $true }) @(@{ t = $nU - 23 * 3600; u = 10; r = $rU }) $nowP
$lrSes = Get-LimitRowModel 'x' ([pscustomobject]@{ used = 50; window_seconds = 18000; resets_at = '2026-11-12T02:00:00Z' }) $lrS $nowP
$lrNone = Get-LimitRowModel 'x' $null @() $nowP
Check 'limit row: "no change in 24h"; 99% band shows 2 decimals and whole_percent propagates; no reading -> "no reading yet"' ($lrFlat.trend -eq 'no change in 24h' -and $lrWhole.used_text -eq '99.00% used' -and $lrWhole.whole_percent -and $null -eq $lrSes.trend -and $lrNone.used_text -eq 'no reading yet' -and $lrNone.fraction -eq 0) "$($lrFlat.trend) | $($lrWhole.used_text) | $($lrNone.used_text)"
$six = @(1..6 | ForEach-Object { Get-LimitRowModel "Weekly $dotc Model $_" ([pscustomobject]@{ used = 10 * $_; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z' }) @() $nowP })
Check 'limit rows: 6 per-model limits -> 6 rows, none cut' ($six.Count -eq 6 -and @($six | Where-Object { $_.used_text -like '*% used' }).Count -eq 6) $six.Count
Check 'card: every scoped limit becomes a row (no "+N more" cut)' ($srcW -match 'foreach \(\$s in @\(\$d\.scoped\)\) \{\s+if \(\$null -eq \$s\) \{ continue \}\s+\$mSamples' -and $srcW -notmatch '\+\{0\} more') ''
Check 'reset line: past -> reset due; unknown -> nothing' ((Format-ResetLine '2026-11-01T00:00:00Z' $now) -like 'Reset due*' -and $null -eq (Format-ResetLine $null $now)) ''
$lr0 = Get-LimitRowModel 'Weekly' ([pscustomobject]@{ used = 0; left = 100; window_seconds = 604800; resets_at = $null }) @() $now
Check '#338: unused window with no reset time -> "Resets after first use"; unknown reset with use stays empty' ($lr0.reset -eq 'Resets after first use' -and $lr0.used_text -like '0*' -and $null -eq (Get-LimitRowModel 'Weekly' ([pscustomobject]@{ used = 30; left = 70; window_seconds = 604800; resets_at = $null }) @() $now).reset) ($lr0 | ConvertTo-Json -Compress)
$l0 = New-Object System.Collections.ArrayList
$z = [pscustomobject]@{ used = 0; left = 100; window_seconds = 604800; resets_at = $null }
Check '#338: Add-WindowSample keeps an empty week with reset 0, dedups, never matches a real reset' ((Add-WindowSample $l0 1000000 $z) -and $l0[0].r -eq 0 -and -not (Add-WindowSample $l0 1000100 $z) -and @(Get-SameWindowSamples $l0 1790000000).Count -eq 0 -and -not (Add-WindowSample $l0 2000000 ([pscustomobject]@{ used = 30; left = 70; window_seconds = 604800; resets_at = $null }))) ''
Check 'row labels match the card: weekly / session / per-model' ((Get-WindowLabel 'weekly' $null 604800 'claude') -eq "Weekly $dotc all models" -and (Get-WindowLabel 'weekly' $null 604800 'codex') -eq 'Weekly limit' -and (Get-WindowLabel 'session' $null 18000 'claude') -eq "Current session $dotc 5 hours" -and (Get-WindowLabel 'weekly' 'Fable' 604800 'claude') -eq "Weekly $dotc Fable") ''
Check 'row labels: Antigravity names the Gemini pool, keeps a scoped name that names its window' ((Get-WindowLabel 'weekly' $null 604800 'antigravity') -eq "Gemini $dotc week" -and (Get-WindowLabel 'session' $null 18000 'antigravity') -eq "Gemini $dotc 5 hours" -and (Get-WindowLabel 'weekly' "Claude and GPT $dotc week" 604800 'antigravity') -eq "Claude and GPT $dotc week" -and (Get-WindowLabel 'session' "Claude and GPT $dotc 5 hours" 18000 'antigravity') -eq "Claude and GPT $dotc 5 hours") ''
Check 'shared Format-QuotaPercent: whole below 99 (98.6->98%) and at 100%, truncated 2 decimals in [99, 100)' (
    (Format-QuotaPercent 0) -eq '0%' -and (Format-QuotaPercent 0.4) -eq '0%' -and (Format-QuotaPercent 12.5) -eq '13%' -and
    (Format-QuotaPercent 98.6) -eq '98%' -and (Format-QuotaPercent 98.999) -eq '98%' -and (Format-QuotaPercent 99) -eq '99.00%' -and
    (Format-QuotaPercent 99.376) -eq '99.37%' -and (Format-QuotaPercent 99.999) -eq '99.99%' -and (Format-QuotaPercent 100) -eq '100%' -and
    (Format-QuotaPercent 99.14) -eq '99.14%' -and (Format-QuotaPercent 99.29) -eq '99.29%' -and (Format-QuotaPercent 99.57) -eq '99.57%') "$(Format-QuotaPercent 98.6) $(Format-QuotaPercent 99.376) $(Format-QuotaPercent 99.999)"
Check 'used/left/rate formatters apply the same shared percent rule and concise rates' (
    (Format-UsedShare 0.4) -eq '0%' -and (Format-UsedShare 12.5) -eq '13%' -and (Format-UsedShare 98.6) -eq '98%' -and (Format-UsedShare 99.376) -eq '99.37%' -and (Format-UsedShare 100) -eq '100%' -and
    (Format-Percent 0.4) -eq '0%' -and (Format-Percent 98.999) -eq '98%' -and (Format-Percent 99) -eq '99.00%' -and (Format-Percent 99.999) -eq '99.99%' -and (Format-Percent 100) -eq '100%' -and
    (Format-Rate 0.003) -eq ('<0.01%/' + [char]0x2060 + 'h') -and (Format-Rate 2.523) -eq ('2.5%/' + [char]0x2060 + 'h')) "$(Format-Percent 99.999) $(Format-Rate 2.523)"
# QA-02 / 05 / 07 regressions
$q2now = [DateTime]::SpecifyKind([DateTime]'2026-11-18T03:20:00', 'Utc')
$q2w = [pscustomobject]@{ used = 2; window_seconds = 604800; resets_at = $q2now.AddHours(167.67).ToString('o') }
$q2p = Get-PaceInfo $q2w @() $q2now
Check 'QA-02: no "run out early" alert in the first hour (speed not judged yet)' ($q2p.runs_out -and $null -eq $q2p.speed_pct -and @(Get-AlertsDue ([pscustomobject]@{ stale = $false; weekly = $q2w; session = $null }) $q2p (ConvertTo-Settings $null 60 $q2now) @{} 'Claude' $q2now | Where-Object { $_.title -match 'run out early' }).Count -eq 0) ''
$q5now = [DateTime]::SpecifyKind([DateTime]'2026-11-18T15:00:00', 'Utc'); $q5r = ConvertTo-Unix ([DateTime]::SpecifyKind([DateTime]'2026-11-21T15:00:00', 'Utc'))
$q5b = Get-DailyBudget ([pscustomobject]@{ used = 60; window_seconds = 604800; resets_at = '2026-11-21T15:00:00Z' }) @(@{ t = $q5r - 5 * 86400 + 3600; u = 20; r = $q5r }) $q5now
Check 'QA-05: a reading from days before midnight does not count as today''s use' ($null -eq $q5b -or $q5b.used_today -lt 10) "$($q5b.used_today)"
Check 'QA-07: 99.999% used reads "99.99%", 99.72 reads "99.72%", 100 reads "100%"' ((Format-UsedShare 99.999) -eq '99.99%' -and (Format-UsedShare 99.72) -eq '99.72%' -and (Format-UsedShare 100) -eq '100%') (Format-UsedShare 99.999)
$wsrc = [IO.File]::ReadAllText($Widget); $usrc = [IO.File]::ReadAllText((Join-Path $Dir 'uninstall.ps1'))
Check 'QA-03 (source check: process start options): uninstall, collector and widget never hold the install folder as working directory' ($wsrc -match "-WorkingDirectory \`$env:USERPROFILE -ArgumentList @\('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File'" -and $wsrc -match '\$psi\.WorkingDirectory = \$env:USERPROFILE' -and $wsrc -match '\[Environment\]::CurrentDirectory = \$env:USERPROFILE' -and $usrc -match '\[Environment\]::CurrentDirectory = \$env:USERPROFILE') ''
$bo = { param($c) [pscustomobject]@{ error = [pscustomobject]@{ code = $c } } }
Check 'QA-06: a click during a 429/5xx backoff does not force a request (#73: behavior)' ((Test-InBackoff (& $bo 'http_429')) -and (Test-InBackoff (& $bo 'http_503')) -and -not (Test-InBackoff (& $bo 'http_401')) -and -not (Test-InBackoff (& $bo 'auth_expired')) -and -not (Test-InBackoff $null) -and -not (Test-InBackoff ([pscustomobject]@{ error = $null })) -and $wsrc.Contains('Start-Refresh (-not (Test-InBackoff $script:Data))')) ''
# Pill/hero show the limit that runs out first
$bn = [DateTime]::SpecifyKind([DateTime]'2026-11-14T12:00:00', 'Utc')
$bw = { param($u) [pscustomobject]@{ used = $u; window_seconds = 604800; resets_at = '2026-11-18T12:00:00Z' } }
$bs = { param($u, $r = '2026-11-14T14:00:00Z') [pscustomobject]@{ used = $u; window_seconds = 18000; resets_at = $r } }
Check 'binding limit: 5-hour session with less left wins' ((Get-BindingLimit ([pscustomobject]@{ weekly = (& $bw 45); session = (& $bs 80) }) $bn).kind -eq 'session' -and (Get-BindingLimit ([pscustomobject]@{ weekly = (& $bw 45); session = (& $bs 80) }) $bn).left -eq 20) ''
Check 'binding limit: weekly when it has less left, on a tie, or when the session reset passed or is missing' ((Get-BindingLimit ([pscustomobject]@{ weekly = (& $bw 70); session = (& $bs 10) }) $bn).kind -eq 'weekly' -and (Get-BindingLimit ([pscustomobject]@{ weekly = (& $bw 50); session = (& $bs 50) }) $bn).kind -eq 'weekly' -and (Get-BindingLimit ([pscustomobject]@{ weekly = (& $bw 45); session = (& $bs 90 '2026-11-14T11:00:00Z') }) $bn).kind -eq 'weekly' -and (Get-BindingLimit ([pscustomobject]@{ weekly = (& $bw 45); session = $null }) $bn).kind -eq 'weekly') ''
# ---- history
$h = New-History
$d1 = [pscustomobject]@{ stale = $false; fetched_at = '2026-11-12T00:00:00Z'; weekly = $wk; session = $null }
$a1 = Add-HistorySample $h $d1
$a2 = Add-HistorySample $h ([pscustomobject]@{ stale = $false; fetched_at = '2026-11-12T00:02:00Z'; weekly = $wk; session = $null })
$a3 = Add-HistorySample $h ([pscustomobject]@{ stale = $true; fetched_at = '2026-11-12T00:09:00Z'; weekly = $wk; session = $null })
$a4 = Add-HistorySample $h ([pscustomobject]@{ stale = $false; fetched_at = '2026-11-12T00:06:00Z'; weekly = $wk; session = $null })
Check 'history: first kept, <5 min skipped, stale skipped, 5+ min kept' ($a1 -and -not $a2 -and -not $a3 -and $a4 -and $h.w.Count -eq 2 -and $h.s.Count -eq 0) "$a1 $a2 $a3 $a4 count=$($h.w.Count)"
$h3 = New-History
[void](Add-HistorySample $h3 ([pscustomobject]@{ stale = $false; fetched_at = '2026-11-13T00:00:00Z'; weekly = $wk; session = $null }))   # clock a day ahead
$added3 = @(0..11 | Where-Object { Add-HistorySample $h3 ([pscustomobject]@{ stale = $false; fetched_at = ([DateTime]'2026-11-12T00:00:00Z').ToUniversalTime().AddMinutes(5 * $_).ToString('o'); weekly = $wk; session = $null }) }).Count
Check 'QA-03 #91: after a clock ran a day ahead, new 5-minute samples are kept again' ($added3 -eq 12 -and $h3.w.Count -eq 12) "added=$added3 rows=$($h3.w.Count)"
[void]$h.w.Insert(0, @{ t = $nU - 20 * 86400; u = 1; r = $rU - 3 * 604800 })
$hp = Join-Path $Root 'history.json'
[IO.File]::WriteAllText($hp, (ConvertTo-HistoryJson $h $nU))
$h2 = Read-History $hp
Check 'history: JSON round trip keeps rows, prunes >15 days' ($h2.w.Count -eq 2 -and $h2.w[0].u -eq 60 -and $h2.w[0].r -eq $rU) ([IO.File]::ReadAllText($hp))
[IO.File]::WriteAllText($hp, 'not json')
Check 'history: corrupt file -> empty history, no crash' ((Read-History $hp).w.Count -eq 0) ''
Check '#75: corrupt history kept as .corrupt' ((Test-Path -LiteralPath "$hp.corrupt") -and [IO.File]::ReadAllText("$hp.corrupt") -eq 'not json') ''
$jp = Join-Path $Root 'atomic.json'
[IO.File]::WriteAllText($jp, '{broken')
$rj = Read-JsonFile $jp
Write-AtomicText $jp '{"a":1}'; Write-AtomicText $jp '{"a":2}'
Check '#75: unreadable settings kept as .corrupt; atomic write replaces, no BOM, no temp left' ($null -eq $rj -and [IO.File]::ReadAllText("$jp.corrupt") -eq '{broken' -and [IO.File]::ReadAllText($jp) -eq '{"a":2}' -and [IO.File]::ReadAllBytes($jp)[0] -eq 123 -and @(Get-ChildItem -LiteralPath $Root -Filter 'atomic.json.*.tmp').Count -eq 0) ([IO.File]::ReadAllText($jp))

# ---- placement clearance (physical px; tray from 1541, anchor pill 1378-1533)
$tray = [pscustomobject]@{ Left = 1541; Top = 1140; Right = 1920; Bottom = 1200 }
$anc = [pscustomobject]@{ Left = 1378; Top = 1146; Right = 1533; Bottom = 1194 }
Check 'clear: pill over the tray chevron moves left of it' ((Get-ClearX 1445 1146 155 48 $tray $null) -eq (1541 - 8 - 155)) (Get-ClearX 1445 1146 155 48 $tray $null)
Check 'clear: pill already clear is not moved' ((Get-ClearX 900 1146 155 48 $tray $null) -eq 900) ''
Check 'clear: Codex over the Claude pill moves left of it' ((Get-ClearX 1300 1146 155 48 $tray $anc) -eq (1378 - 8 - 155)) (Get-ClearX 1300 1146 155 48 $tray $anc)
Check 'clear: other rows (vertical taskbar etc.) untouched' ((Get-ClearX 1445 100 155 48 $tray $anc) -eq 1445) ''

# ---- settings
$sd = ConvertTo-Settings $null 120
Check 'settings: defaults (2 min, countdown pill, no details, alerts at 25/10, every taskbar)' ($sd.poll -eq 120 -and $sd.pill -eq 'countdown' -and -not $sd.details -and $sd.alerts -and (@($sd.alert_at) -join ',') -eq '25,10' -and $sd.all_taskbars -and -not $sd.compact) ''
$sj = '{"placement":"manual","x":5,"y":6,"poll":7,"pill":"nonsense","compact":true,"alerts":false,"alert_at":[],"alert_runout":false,"all_taskbars":false}' | ConvertFrom-Json
$sv = ConvertTo-Settings $sj 120
Check 'settings: invalid values fall back; empty threshold list stays empty' ($sv.placement -eq 'manual' -and $sv.x -eq 5 -and $sv.poll -eq 120 -and $sv.pill -eq 'countdown' -and $sv.compact -and -not $sv.alerts -and @($sv.alert_at).Count -eq 0 -and -not $sv.all_taskbars) (@($sv.alert_at).Count)

$sm1 = ConvertTo-Settings ('{"pill":"budget","details":true}' | ConvertFrom-Json) 60
$sm2 = ConvertTo-Settings ('{"v":2,"pill":"budget"}' | ConvertFrom-Json) 60
Check 'settings: pre-v2 file moves to the countdown pill; a v2 choice of budget stays; details persists' ($sm1.pill -eq 'countdown' -and $sm1.details -and $sm2.pill -eq 'budget') "$($sm1.pill) $($sm2.pill)"
# QA-01 regression: damaged settings values never stop the widget from starting
$bad = $null; $bs = $null
try { $bs = ConvertTo-Settings ('{"placement":"manual","x":"abc","y":5,"poll":"abc","v":"abc","pill":"budget","alert_at":["abc",25,"10"]}' | ConvertFrom-Json) 60 $nowP } catch { $bad = $_.Exception.Message }
Check 'QA-01: text where numbers belong -> defaults, no exception' ($null -eq $bad -and $bs.placement -eq 'auto' -and $bs.poll -eq 60 -and $bs.pill -eq 'countdown' -and (@($bs.alert_at) -join ',') -eq '25,10') "$bad"
$bad2 = $null; try { $bs2 = ConvertTo-Settings ('{"snooze_until":1e30,"x":1e300,"y":1,"placement":"manual"}' | ConvertFrom-Json) 60 $nowP; [void](Format-SnoozeEnd $bs2.snooze_until $nowP) } catch { $bad2 = $_.Exception.Message }
Check 'QA-01: far-future snooze / huge position -> ignored, no exception' ($null -eq $bad2 -and $bs2.snooze_until -eq 0 -and $bs2.placement -eq 'auto') "$bad2"
Check 'QA-01: JSON that is not an object (array root) -> defaults' ((ConvertTo-Settings ('[1,2]' | ConvertFrom-Json) 60 $nowP).poll -eq 60) ''
# Invoke-Alerts: an alert Windows refused is not marked as shown; it is retried after 15 minutes
function Show-Toast { param($Title, $Text) $script:ToastCalls++; return $script:ToastOk }
function Get-WindowSamples { param($Key) return @() }
function Save-AlertsSent { $script:AlertSaves++ }
$script:Settings = ConvertTo-Settings $null 60; $script:ProductName = 'Claude'; $script:AlertsSent = @{}; $script:AlertRetryAt = @{}
$script:ToastCalls = 0; $script:AlertSaves = 0; $script:ToastOk = $false
$iaData = [pscustomobject]@{ stale = $false; weekly = [pscustomobject]@{ used = 95; window_seconds = 604800; resets_at = [DateTime]::UtcNow.AddHours(30).ToString('o') }; session = $null }
Invoke-Alerts $iaData; $iaFirst = $script:ToastCalls; Invoke-Alerts $iaData
Check 'alerts: a refused toast stays due (not marked shown) and is not retried within 15 min' ($iaFirst -ge 1 -and $script:AlertsSent.Count -eq 0 -and $script:ToastCalls -eq $iaFirst -and $script:AlertSaves -eq 0) "calls=$($script:ToastCalls) sent=$($script:AlertsSent.Count)"
$script:AlertRetryAt = @{}; $script:ToastOk = $true
Invoke-Alerts $iaData
Check 'alerts: once Windows shows it, the alert is recorded and saved' ($script:AlertsSent.Count -ge 1 -and $script:ToastCalls -eq 2 * $iaFirst -and $script:AlertSaves -eq 1) "calls=$($script:ToastCalls) sent=$($script:AlertsSent.Count)"
$src0 = [IO.File]::ReadAllText($Widget)
$fa1 = $(try { Format-AlertAt @(25, 10) } catch { 'missing' }); $fa0 = $(try { Format-AlertAt @() } catch { 'missing' })
Check 'QA-08 #96: alert thresholds are shown as share used' ($fa1 -eq '75%, 90% used' -and $fa0 -eq '' -and $src0.Contains('$at = Format-AlertAt $s.alert_at') -and $src0.Contains('You will be told at {0}{1}.') -and -not $src0.Contains('{0} left{1}')) $fa1
$rf = [regex]::Match($src0, '(?s)function Start-Refresh \{.*?\n\}').Value; $cf = [regex]::Match($src0, '(?s)function Complete-Refresh \{.*?timed out.*?\n    \}').Value
Check 'QA-16 #104: a failed or timed-out manual refresh clears the refreshing flag' (([regex]::Matches($rf, 'ManualRefresh = \$false')).Count -eq 2 -and $cf -match 'ManualRefresh = \$false') ''
# ---- alerts
$aset = ConvertTo-Settings $null 60
$rk = [long][Math]::Round($rU / 3600.0)
$dat = { param($u, $su = $null, [bool]$stale = $false) [pscustomobject]@{ stale = $stale; weekly = [pscustomobject]@{ used = $u; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z' }; session = $(if ($null -ne $su) { [pscustomobject]@{ used = $su; window_seconds = 18000; resets_at = '2026-11-12T02:00:00Z' } } else { $null }) } }
$sent = @{}
$a1 = @(Get-AlertsDue (& $dat 89) $null $aset $sent 'Claude' $nowP)
Check 'alerts: 11% left -> one alert, marks the 25% threshold' ($a1.Count -eq 1 -and $a1[0].title -eq 'Claude: 89% of the weekly limit used' -and (@($a1[0].keys) -join ',') -eq "w:$rk`:25") "$($a1[0].title) | $($a1[0].keys -join ',')"
foreach ($k in $a1[0].keys) { $sent[$k] = 1 }
Check 'alerts: same level again -> nothing' (@(Get-AlertsDue (& $dat 89.5) $null $aset $sent 'Claude' $nowP).Count -eq 0) ''
$a2 = @(Get-AlertsDue (& $dat 92.45) $null $aset $sent 'Claude' $nowP)
Check 'alerts: crossing 10% -> one more alert as whole percent below 99' ($a2.Count -eq 1 -and $a2[0].title -match ': 92% of the weekly limit used' -and (@($a2[0].keys) -contains "w:$rk`:10")) ($a2 | ForEach-Object { $_.title })
$a3 = @(Get-AlertsDue (& $dat 95) $null $aset @{} 'Claude' $nowP)
Check 'alerts: first reading already below 10% -> a single alert, both thresholds marked' ($a3.Count -eq 1 -and @($a3[0].keys).Count -eq 2) ($a3[0].keys -join ',')
$fastP = Get-PaceInfo ([pscustomobject]@{ used = 60; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z' }) @() $nowP
$a4 = @(Get-AlertsDue (& $dat 60) $fastP $aset @{} 'Claude' $nowP)
Check 'alerts: on track to run out early (28 h before reset) -> run-out alert' ($a4.Count -eq 1 -and $a4[0].title -eq 'Claude: on track to run out early' -and $a4[0].text -match 'about 11% a day') "$($a4[0].title) | $($a4[0].text)"
$a5 = @(Get-AlertsDue (& $dat 20 92) $null $aset @{} 'Claude' $nowP)
Check 'alerts: 5-hour window at 8% left -> alert' ($a5.Count -eq 1 -and $a5[0].title -match '5-hour limit almost used \(92% used\)') ($a5 | ForEach-Object { $_.title })
$aWholeLow = @(Get-AlertsDue ([pscustomobject]@{ stale = $false; weekly = [pscustomobject]@{ used = 92; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z'; whole_percent = $true }; session = $null }) $null $aset @{} 'Codex' $nowP)
$aWhole99 = @(Get-AlertsDue ([pscustomobject]@{ stale = $false; weekly = [pscustomobject]@{ used = 99; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z'; whole_percent = $true }; session = $null }) $null $aset @{} 'Codex' $nowP)
Check 'alerts: whole-percent window omits ≈ below 99 and keeps ≈ at 99.00%' ($aWholeLow.Count -eq 1 -and $aWholeLow[0].title -eq 'Codex: 92% of the weekly limit used' -and $aWholeLow[0].text -notlike '*Source reports whole percent.*' -and $aWhole99.Count -eq 1 -and $aWhole99[0].title -like '*99.00% ≈ of the weekly limit used*' -and $aWhole99[0].text -like '*Source reports whole percent.*') "$($aWholeLow[0].title) | $($aWhole99[0].title)"
$aoff = ConvertTo-Settings ('{"alerts":false}' | ConvertFrom-Json) 60
# #36 regression: the reported reset drifting across :30 is still the same window (no second alert)
$datR = { param($u, $reset) [pscustomobject]@{ stale = $false; weekly = [pscustomobject]@{ used = $u; window_seconds = 604800; resets_at = $reset }; session = $null } }
$dr1 = @(Get-AlertsDue (& $datR 89.5 '2026-11-15T12:35:00Z') $null $aset $sent 'Claude' $nowP)
$dr2 = @(Get-AlertsDue (& $datR 89.5 '2026-11-15T11:25:00Z') $null $aset $sent 'Claude' $nowP)
Check '#36: reset drifting 35 min later or earlier -> no repeat alert' ($dr1.Count -eq 0 -and $dr2.Count -eq 0) (($dr1 + $dr2) | ForEach-Object { $_.title })
$dr3 = @(Get-AlertsDue (& $datR 89 '2026-11-22T12:00:00Z') $null $aset $sent 'Claude' $nowP)
Check '#36: the next window still alerts' ($dr3.Count -eq 1) ''
Check '#36: Test-AlertSent matches only the neighbouring hours' ((Test-AlertSent @{ 's:100' = 1 } 's' 101) -and (Test-AlertSent @{ 's:100' = 1 } 's' 99) -and -not (Test-AlertSent @{ 's:100' = 1 } 's' 102) -and -not (Test-AlertSent @{ 'w:100:25' = 1 } 'w' 100 ':10')) ''
# #29 regression: a damaged alerts.json never stops the widget from starting
$script:AlertsPath = Join-Path $Root 'alerts.json'
[IO.File]::WriteAllText($script:AlertsPath, '{"w:1:25":"abc","w:1:10":1795000000,"s:2":null,"s:3":[1,2]}', $utf8)
$as1 = $null; $ase = $null; try { $as1 = Read-AlertsSent } catch { $ase = $_.Exception.Message }
Check '#29: bad values in alerts.json skipped, valid ones kept' ($null -eq $ase -and $as1.Count -eq 1 -and $as1['w:1:10'] -eq 1795000000) "$ase $($as1.Keys -join ',')"
[IO.File]::WriteAllText($script:AlertsPath, '[1,2]', $utf8)
$as2 = $null; $ase = $null; try { $as2 = Read-AlertsSent } catch { $ase = $_.Exception.Message }
Check '#29: alerts.json that is not an object -> empty set, no error' ($null -eq $ase -and $as2 -is [hashtable] -and $as2.Count -eq 0) $ase
# #32 regression: a saved or computed position is pulled back onto its monitor
$cp1 = Get-ClampedPosition 3000 900 160 40 0 0 1920 1080
$cp2 = Get-ClampedPosition -200 -50 160 40 0 0 1920 1080
$cp3 = Get-ClampedPosition 100 200 160 40 0 0 1920 1080
$cp4 = Get-ClampedPosition 5000 5000 160 40 0 0 0 0
Check '#32: off-screen pill clamped onto the monitor; inside or unknown monitor unchanged' ($cp1.x -eq 1760 -and $cp1.y -eq 900 -and $cp2.x -eq 0 -and $cp2.y -eq 0 -and $cp3.x -eq 100 -and $cp3.y -eq 200 -and $cp4.x -eq 5000) "$($cp1.x),$($cp1.y) $($cp2.x),$($cp2.y)"
Check 'alerts: off, or stale data -> nothing' (@(Get-AlertsDue (& $dat 95) $fastP $aoff @{} 'Claude' $nowP).Count -eq 0 -and @(Get-AlertsDue (& $dat 95 95 $true) $fastP $aset @{} 'Claude' $nowP).Count -eq 0) ''

# ---- today's budget (local midnight baseline)
$nowL = (Get-Date).Date.AddHours(15)
$nowB = $nowL.ToUniversalTime()
$resetB = $nowB.AddHours(84)
$rUB = ConvertTo-Unix $resetB
$midUB = ConvertTo-Unix ((Get-Date).Date.ToUniversalTime())
$wb = [pscustomobject]@{ used = 46; window_seconds = 604800; resets_at = $resetB.ToString('o') }
$b1 = Get-DailyBudget $wb @(@{ t = $midUB - 3600; u = 40; r = $rUB }, @{ t = $midUB + 3600; u = 42; r = $rUB }) $nowB
$expBudget = 60 / ((84 + 15) / 24.0)
Check 'budget: 60% left at midnight over 4.1 days = 14.5%/day; 6% used today' ($null -ne $b1 -and [Math]::Abs($b1.budget - $expBudget) -lt 1e-6 -and [Math]::Abs($b1.used_today - 6) -lt 1e-9 -and -not $b1.over) "$($b1.budget) $($b1.used_today)"
Check 'budget: no reading near midnight -> none (pill falls back to the countdown)' ($null -eq (Get-DailyBudget $wb @(@{ t = $midUB + 5 * 3600; u = 44; r = $rUB }) $nowB)) ''
$b2 = Get-DailyBudget ([pscustomobject]@{ used = 80; window_seconds = 604800; resets_at = $resetB.ToString('o') }) @(@{ t = $midUB - 60; u = 40; r = $rUB }) $nowB
Check 'budget: 40% used today -> over budget' ($b2.over) "$($b2.used_today) of $($b2.budget)"
$pvB = Get-PaceView (Get-PaceInfo $wb @() $nowB) $null $nowB $b1
Check 'view: today line in the pace box' (($pvB.lines -join ' ') -match 'Today: 6% used of a 15% daily budget\.') ($pvB.lines -join ' || ')

# ---- chart geometry (286 x 58, half-way through the week, 60% used, running out)
$g = Get-ChartGeometry $wk @(@{ t = $nU - 4 * 3600; u = 56; r = $rU }) $fastP $nowP 286 58
Check 'chart: starts at 0% at the window start, ends at now (x=143, y=23.2)' ($g.actual[0][0] -eq 0 -and $g.actual[0][1] -eq 58 -and $g.now[0] -eq 143 -and $g.now[1] -eq 23.2 -and @($g.actual).Count -eq 3) (($g.actual | ForEach-Object { "($($_[0]),$($_[1]))" }) -join ' ')
Check 'chart: even pace diagonal and a forecast to 100% at run-out' ($g.even[1][0] -eq 286 -and $g.even[1][1] -eq 0 -and $g.forecast[1][1] -eq 0 -and $g.forecast[1][0] -lt 286 -and $g.runs_out) (($g.forecast | ForEach-Object { "($($_[0]),$($_[1]))" }) -join ' ')
$gw = Get-ChartGeometry $wk @(@{ t = $nU - 4 * 3600; u = 56; r = $rU }) $fastP $nowP 722 110
$gTicks = @($gw.day_ticks); $gLabels = @($gw.day_labels)
$tickOk = $gTicks.Count -ge 6 -and $gTicks.Count -le 7 -and @($gTicks | Where-Object { $_ -le 0 -or $_ -ge 722 }).Count -eq 0
for ($ti = 1; $ti -lt $gTicks.Count; $ti++) { if ($gTicks[$ti] -le $gTicks[$ti - 1]) { $tickOk = $false } }
Check 'chart: a day tick at each local midnight, day names under the days, reset marker at the right edge' ($tickOk -and $gLabels.Count -ge 6 -and $gLabels.Count -le 8 -and @($gLabels | Where-Object { $_.text -notmatch '^\w{3}$' }).Count -eq 0 -and $gw.reset_x -eq 722) ("ticks=$($gTicks.Count) labels=" + (($gLabels | ForEach-Object { $_.text }) -join ','))
$gn = Get-ChartGeometry $wk @() $fastP $nowP 70 40
Check 'chart: no day name on a day narrower than 30 DIP' (@($gn.day_labels).Count -eq 0) @($gn.day_labels).Count

# ---- trends (per-model 24 h change, credit spend)
$tr = Get-Trend @(@{ t = $nU - 30 * 3600; u = 5; r = $rU }, @{ t = $nU - 20 * 3600; u = 10; r = $rU }, @{ t = $nU - 2 * 3600; u = 15; r = $rU }) 18 $nU 24 6 $rU
Check 'trend: +8 pts vs the oldest reading 6-24 h old' ([Math]::Abs($tr.delta - 8) -lt 1e-9 -and [Math]::Abs($tr.hours - 20) -lt 1e-9) "$($tr.delta) $($tr.hours)"
$tc = Get-Trend @(@{ t = $nU - 72 * 3600; v = 63750 }, @{ t = $nU - 3600; v = 62600 }) 62500 $nU 168 12
Check 'trend: credits spent over 3 days = -1,250' ($tc.delta -eq -1250) $tc.delta
$hm = New-History
$dm = [pscustomobject]@{ stale = $false; fetched_at = '2026-11-12T00:00:00Z'; weekly = $wk; session = $null; scoped = @([pscustomobject]@{ id = 'seven_day_fable'; name = 'Fable'; used = 2; window_seconds = 604800; resets_at = '2026-11-15T12:00:00Z' }); credits = [pscustomobject]@{ balance = 62500 }; extra_usage = $null }
[void](Add-HistorySample $hm $dm)
$hp2 = Join-Path $Root 'history2.json'
[IO.File]::WriteAllText($hp2, (ConvertTo-HistoryJson $hm $nU))
$hm2 = Read-History $hp2
Check 'history v2: per-model and credit series round-trip' ($hm2.m['seven_day_fable'].Count -eq 1 -and $hm2.m['seven_day_fable'][0].u -eq 2 -and $hm2.c.Count -eq 1 -and $hm2.c[0].v -eq 62500 -and $hm2.w.Count -eq 1) ([IO.File]::ReadAllText($hp2))
$hpV1 = Join-Path $Root 'history-v1.json'
[IO.File]::WriteAllText($hpV1, ('{{"v":1,"w":[[{0},45,{1}]],"s":[[{0},12,{2}]]}}' -f [long]($nU - 600), [long]$rU, [long]($nU + 3600)))
$hv1 = Read-History $hpV1
Check 'history v1 files still load' ($hv1.w.Count -eq 1 -and $hv1.w[0].u -eq 45 -and $hv1.s.Count -eq 1 -and $hv1.s[0].u -eq 12 -and $hv1.m.Count -eq 0 -and $hv1.c.Count -eq 0) ([IO.File]::ReadAllText($hpV1))

# ---- alert snooze
$sz = ConvertTo-Settings $null 60
$sz.snooze_until = $nU + 3600
Check 'snooze: due alerts are held while snoozed' (@(Get-AlertsDue (& $dat 95) $fastP $sz @{} 'Claude' $nowP).Count -eq 0 -and (Test-Snoozed $sz $nowP)) ''
$sz.snooze_until = $nU - 1
Check 'snooze: once it ends the held alert shows' (@(Get-AlertsDue (& $dat 95) $fastP $sz @{} 'Claude' $nowP).Count -ge 1 -and -not (Test-Snoozed $sz $nowP)) ''
Check 'snooze: 1 hour = now + 3600 s' ((Get-SnoozeUntil '1h' $null $nowP) -eq $nU + 3600) ''
$mo = [DateTimeOffset]::FromUnixTimeSeconds([long](Get-SnoozeUntil 'morning' $null $nowP)).LocalDateTime
Check 'snooze: "tomorrow morning" ends at 08:00 local, in the future, within 1 day 8 h' ($mo.Hour -eq 8 -and $mo.Minute -eq 0 -and $mo -gt $nowP.ToLocalTime() -and ($mo - $nowP.ToLocalTime()).TotalHours -le 32) $mo
Check 'snooze: "until the weekly reset" = reset time; unknown reset -> not offered' ((Get-SnoozeUntil 'reset' $wk $nowP) -eq $rU -and $null -eq (Get-SnoozeUntil 'reset' $null $nowP)) ''
Check 'snooze: resume = 0' ((Get-SnoozeUntil 'off' $null $nowP) -eq 0) ''
$sj2 = ConvertTo-Settings ('{"snooze_until":1795000000}' | ConvertFrom-Json) 60 $nowP
Check 'snooze: saved end time survives a restart' ($sj2.snooze_until -eq 1795000000) $sj2.snooze_until

# ---- watchdog (#23): a widget that died or hung comes back; never after Exit, Start with Windows off or uninstall
$src = [IO.File]::ReadAllText($Widget)
$wdAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $Dir 'watchdog.ps1'), [ref]$tok, [ref]$err)
foreach ($f in $wdAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Get-WatchdogAction', 'Get-WatchdogCollectorStaleSeconds' }, $true)) { . ([scriptblock]::Create($f.Extent.Text)) }
$ok = @{ Installed = $true; StartupOn = $true; ExitedByUser = $false; Running = $true; HeartbeatAge = 20; Responding = $true; WasStale = $false }
function Wd($over) { $a = $ok.Clone(); foreach ($k in $over.Keys) { $a[$k] = $over[$k] }; (Get-WatchdogAction @a).action }
Check 'watchdog: widget gone -> start it' ((Wd @{ Running = $false }) -eq 'start') (Wd @{ Running = $false })
Check 'watchdog: healthy widget -> nothing' ((Wd @{}) -eq 'none') (Wd @{})
Check 'watchdog: after Exit -> stays closed' ((Wd @{ Running = $false; ExitedByUser = $true }) -eq 'none') ''
Check 'watchdog: Start with Windows off -> stays closed' ((Wd @{ Running = $false; StartupOn = $false }) -eq 'none') ''
Check 'watchdog: uninstalled -> nothing' ((Wd @{ Running = $false; Installed = $false }) -eq 'none') ''
Check 'watchdog: stale heartbeat once after sleep, responding -> wait (no restart)' ((Wd @{ HeartbeatAge = 3600 }) -eq 'none' -and (& { $a = $ok.Clone(); $a.HeartbeatAge = 3600; (Get-WatchdogAction @a).stale })) ''
Check 'watchdog: stale twice in a row -> replace' ((Wd @{ HeartbeatAge = 600; WasStale = $true }) -eq 'replace') ''
Check 'watchdog: stale and not responding -> replace' ((Wd @{ HeartbeatAge = 600; Responding = $false }) -eq 'replace') ''
Check 'watchdog: not responding but heartbeat fresh -> nothing' ((Wd @{ Responding = $false }) -eq 'none') ''
Check 'watchdog: live UI with stale collector heartbeat waits once, then replaces on second stale check (#684)' (
    (Wd @{ CollectorHeartbeatAge = 600 }) -eq 'none' -and
    (& { $a = $ok.Clone(); $a.CollectorHeartbeatAge = 600; (Get-WatchdogAction @a).stale }) -and
    (Wd @{ CollectorHeartbeatAge = 600; WasStale = $true }) -eq 'replace' -and
    (Wd @{ CollectorHeartbeatAge = 60; WasStale = $true }) -eq 'none' -and
    (Wd @{ CollectorHeartbeatAge = -1; WasStale = $true }) -eq 'none') ''
$wdPollDir = Join-Path $Root 'wd-poll'; [void](New-Item -ItemType Directory -Path $wdPollDir -Force)
$wdStaleDef = Get-WatchdogCollectorStaleSeconds $wdPollDir
[IO.File]::WriteAllText((Join-Path $wdPollDir 'settings.json'), '{"poll":600}', $utf8)
$wdStale600 = Get-WatchdogCollectorStaleSeconds $wdPollDir
Check 'watchdog: collector stale threshold scales with configured poll interval (default 360 s, 600 s poll -> 1800 s)' ($wdStaleDef -eq 360 -and $wdStale600 -eq 1800) "def=$wdStaleDef p600=$wdStale600"
Check 'widget (source check: WPF wiring): Exit leaves the marker, start clears it, UI writes a heartbeat' ($src -match '(?s)function Stop-Widget \{.*?ExitMarkerPath.*?\n\}' -and $src -match 'Remove-Item -LiteralPath \$script:ExitMarkerPath' -and $src -match '(?s)RenderTimer\.add_Tick\(\{.*?Write-Heartbeat') ''
$pr = { param($exited, $done) @([pscustomobject]@{ HasExited = $exited }, [pscustomobject]@{ IsCompleted = $done }) }
$b1 = & $pr $false $false; $b2 = & $pr $true $false; $b3 = & $pr $true $true
Check 'widget: collector timeout also covers an exited collector whose output pipe is still held (#73: behavior)' ((Test-CollectorBusy $b1[0] $b1[1]) -and (Test-CollectorBusy $b2[0] $b2[1]) -and -not (Test-CollectorBusy $b3[0] $b3[1]) -and $src.Contains('if (Test-CollectorBusy $p $script:ProcOut)')) ''

# ---- collector timeout stops the whole process tree (#23), including children left by an exited collector
if (Test-FilterMatchesAny @('collector timeout: parent and child both stopped', 'collector timeout: child left by an exited collector stopped', 'QA-04 #92: uninstall.ps1 stops the widget and its collector child', 'QA-04 #92: install.ps1 stops the widget and its collector child')) {
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Add-CompiledType', 'Initialize-Native', 'Stop-ProcessTree' }, $true)) { . ([scriptblock]::Create($f.Extent.Text)) }
Initialize-Native
$ps = Join-Path $PSHOME 'powershell.exe'
function Get-Children([int]$id) { @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $id" -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.ProcessId }) }
function Start-Tree([int]$parentSeconds) {
    $p = Start-Process -FilePath $ps -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile', '-Command', "Start-Process -FilePath '$ps' -WindowStyle Hidden -ArgumentList '-NoProfile','-Command','Start-Sleep 90'; Start-Sleep $parentSeconds")
    $kids = @(); $deadline = [DateTime]::UtcNow.AddSeconds(20)
    while ($kids.Count -eq 0 -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 300; $kids = Get-Children $p.Id }
    return @{ root = $p; kids = $kids }
}
$t1 = Start-Tree 90
$n1 = Stop-ProcessTree $t1.root.Id; Start-Sleep -Milliseconds 700
$alive1 = @(@($t1.root.Id) + $t1.kids | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
Check 'collector timeout: parent and child both stopped' ($t1.kids.Count -ge 1 -and $n1 -ge 2 -and $alive1.Count -eq 0) "kids=$($t1.kids -join ',') stopped=$n1 alive=$($alive1 -join ',')"
$t2 = Start-Tree 2
[void]$t2.root.WaitForExit(15000)
[void](Stop-ProcessTree $t2.root.Id -SkipRoot); Start-Sleep -Milliseconds 700
$alive2 = @($t2.kids | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
Check 'collector timeout: child left by an exited collector stopped' ($t2.kids.Count -ge 1 -and $t2.root.HasExited -and $alive2.Count -eq 0) "kids=$($t2.kids -join ',') alive=$($alive2 -join ',')"
foreach ($id in @($t1.kids + $t2.kids)) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
# QA-04 #92: uninstall and reinstall stop the widget's collector too, or it writes its state file back into the removed folder
foreach ($sp in @('uninstall.ps1', 'install.ps1')) {
    $sPath = Join-Path $Dir $sp
    $sAst = [System.Management.Automation.Language.Parser]::ParseFile($sPath, [ref]$tok, [ref]$err)
    $sSrc = [IO.File]::ReadAllText($sPath)
    & {
        foreach ($f in $sAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Stop-ProcessTree' }, $true)) { . ([scriptblock]::Create($f.Extent.Text)) }
        $t4 = Start-Tree 90
        $e4 = ''; try { Stop-ProcessTree $t4.root.Id } catch { $e4 = $_.Exception.Message }
        Start-Sleep -Milliseconds 700
        $alive4 = @(@($t4.root.Id) + $t4.kids | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
        foreach ($id in $t4.kids) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
        Check "QA-04 #92: $sp stops the widget and its collector child" ($t4.kids.Count -ge 1 -and $alive4.Count -eq 0 -and -not $e4 -and $sSrc.Contains('try { Stop-ProcessTree ([int]$p.ProcessId)')) "kids=$($t4.kids -join ',') alive=$($alive4 -join ',') $e4"
    }
}
}

# ---- QA bug hunt 2026-11-16 (#30, #31, #35, #37, #38): code paths that need Windows, checked in the source
$insSrc = [IO.File]::ReadAllText((Join-Path $Dir 'install.ps1')); $unSrc = [IO.File]::ReadAllText((Join-Path $Dir 'uninstall.ps1')); $wdSrc = [IO.File]::ReadAllText((Join-Path $Dir 'watchdog.ps1'))
Check '#35 (source check: WPF timer wiring): widget tick error stops the collector tree (Reset-Refresh)' ($src -match '(?s)function Reset-Refresh \{.*?Start-TreeStop \$p' -and $src -match 'catch \{[^}]*Reset-Refresh') ''
Check '#35: watchdog replace ends each widget tree' ($wdSrc -match '/T /F /PID') ''
Check '#37 (source check: WPF event wiring): lost mouse capture ends a drag (LostMouseCapture -> Complete-Drag)' ($src -match '(?s)add_LostMouseCapture\(\{.*?Complete-Drag') ''
Check '#30: reinstall keeps Start with Windows off' ($insSrc -match '\$HadShortcut\s*=\s*Test-Path' -and $insSrc -match 'if \(\$WasInstalled -and -not \$HadShortcut\)') ''
Check '#31: uninstaller task may start on battery' ($unSrc -match 'Register-ScheduledTask[^\n]*-Settings \$settings' -and $unSrc -match 'AllowStartIfOnBatteries') ''
# #38 regression: a failed process query never starts a second widget
foreach ($f in $wdAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Invoke-Watchdog', 'Write-WatchdogLog' }, $true)) { . ([scriptblock]::Create($f.Extent.Text)) }
$saveAppDir = $script:AppDir; $saveLad = $env:LOCALAPPDATA
$wdLad = Join-Path $Root 'wd-lad'; [void](New-Item -ItemType Directory -Path (Join-Path $wdLad 'PantheonWidget') -Force)
[IO.File]::WriteAllText((Join-Path $wdLad 'PantheonWidget\pantheon-widget.ps1'), '#', $utf8)
$script:AppName = 'PantheonWidget'; $script:WidgetFile = 'pantheon-widget.ps1'; $script:ProductName = 'Pantheon'; $script:StaleSeconds = 180
$script:WdStarts = 0
function Get-CimInstance { throw 'WMI is not available (simulated)' }
function Start-Process { $script:WdStarts++ }
try { $env:LOCALAPPDATA = $wdLad; Invoke-Watchdog } finally { $env:LOCALAPPDATA = $saveLad; Remove-Item function:Get-CimInstance, function:Start-Process; $script:AppDir = $saveAppDir }
$wdLog = Join-Path $wdLad 'PantheonWidget\watchdog.log'
Check '#38: watchdog process query failed -> no start, logged, no state change' ($script:WdStarts -eq 0 -and (Test-Path $wdLog) -and ([IO.File]::ReadAllText($wdLog) -match 'skipped this check') -and -not (Test-Path (Join-Path $wdLad 'PantheonWidget\watchdog-state'))) "starts=$($script:WdStarts)"

# ---- pills stay visible over shell overlays (#24)
foreach ($fn in 'Add-CompiledType', 'Initialize-Native') { foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fn }, $true)) { . ([scriptblock]::Create($f.Extent.Text)) } }
Initialize-Native
Check 'full screen: Start, Search, Task View, Alt+Tab and the screenshot overlay never hide the pills' ([UsageWidget.Native]::IsShellSurface('Windows.UI.Core.CoreWindow', 'SearchHost') -and [UsageWidget.Native]::IsShellSurface('Windows.UI.Core.CoreWindow', 'StartMenuExperienceHost') -and [UsageWidget.Native]::IsShellSurface('XamlExplorerHostIslandWindow', 'explorer') -and [UsageWidget.Native]::IsShellSurface('XamlWindow', 'SnippingTool') -and [UsageWidget.Native]::IsShellSurface('MultitaskingViewFrame', '')) ''
# ---- a collector is stopped away from the window: a process list that hangs cannot stop the heartbeat
if (Test-FilterMatchesAny @('stuck process list: the window goes on and writes its heartbeat', 'stuck process list: no new collector until the limit, then it goes on and logs it', 'stuck process list: the collector is ended once the list answers', 'stuck process list (guard): nothing on the window''s thread asks for the process list')) {
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Start-TreeStop', 'Test-TreeStopping', 'Reset-Refresh', 'Write-Heartbeat', 'Write-Log', 'Test-CollectorBusy', 'Complete-Refresh', 'Write-CollectorLog' }, $true)) { . ([scriptblock]::Create($f.Extent.Text)) }
Add-Type -TypeDefinition 'using System; using System.Collections.Generic; using System.Threading; public static class StuckList { public static ManualResetEvent Go = new ManualResetEvent(false); public static List<int[]> Read() { Go.WaitOne(60000); return new List<int[]>(); } public static Func<List<int[]>> Reader { get { return Read; } } }'
$tsSave = @{ AppDir = $script:AppDir; LogPath = $script:LogPath; HeartbeatPath = $script:HeartbeatPath }
$script:AppDir = Join-Path $Root 'tree-stop'; [void](New-Item -ItemType Directory -Path $script:AppDir -Force)
$script:LogPath = Join-Path $script:AppDir 'widget.log'; $script:HeartbeatPath = Join-Path $script:AppDir 'heartbeat'
$script:TreeStop = $null; $script:TreeStopLimitSeconds = 20; $script:CollectorTimeoutSeconds = 1; $script:LastCollectorSig = ''
function Update-View { }
$goodLister = [UsageWidget.TreeStop]::Lister
try {
    [UsageWidget.TreeStop]::Lister = [StuckList]::Reader
    $stuck = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile', '-Command', 'Start-Sleep 90'; $stuckId = $stuck.Id
    $script:Proc = $stuck; $script:ProcOut = (New-Object 'System.Threading.Tasks.TaskCompletionSource[string]').Task; $script:ProcStarted = [DateTime]::UtcNow.AddSeconds(-5)
    $clock = [Diagnostics.Stopwatch]::StartNew(); Complete-Refresh; Write-Heartbeat; $took = $clock.ElapsedMilliseconds
    Check 'stuck process list: the window goes on and writes its heartbeat' ($took -lt 2000 -and (Test-Path $script:HeartbeatPath) -and $null -eq $script:Proc -and $null -ne $script:TreeStop -and -not $script:TreeStop.IsCompleted) "$took ms"
    $wait1 = Test-TreeStopping; $script:TreeStopAt = [DateTime]::UtcNow.AddSeconds(-21); $task = $script:TreeStop; $wait2 = Test-TreeStopping
    Check 'stuck process list: no new collector until the limit, then it goes on and logs it' ($wait1 -and -not $wait2 -and [IO.File]::ReadAllText($script:LogPath) -match 'collector stop not finished after 20 s') "$wait1 $wait2"
    [void][StuckList]::Go.Set(); [void]$task.Wait(10000)
    # Windows ends a killed process a moment after Kill() returns, so its end is waited for.
    $gone = [Diagnostics.Stopwatch]::StartNew(); while ((Get-Process -Id $stuckId -ErrorAction SilentlyContinue) -and $gone.ElapsedMilliseconds -lt 10000) { Start-Sleep -Milliseconds 50 }
    Check 'stuck process list: the collector is ended once the list answers' ($task.IsCompleted -and $null -eq (Get-Process -Id $stuckId -ErrorAction SilentlyContinue)) "stop done: $($task.IsCompleted), waited $($gone.ElapsedMilliseconds) ms"
} finally { [UsageWidget.TreeStop]::Lister = $goodLister; [void][StuckList]::Go.Set(); foreach ($k in $tsSave.Keys) { Set-Variable -Scope Script -Name $k -Value $tsSave[$k] }; Remove-Item function:Update-View; Stop-Process -Id $stuckId -Force -ErrorAction SilentlyContinue }
$slow = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -in 'Get-CimInstance', 'Get-WmiObject', 'Invoke-RestMethod', 'Invoke-WebRequest', 'Get-ScheduledTask', 'Wait-Process' }, $true) | ForEach-Object { "$($_.GetCommandName()) line $($_.Extent.StartLineNumber)" })
$syncStops = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Stop-ProcessTree' }, $true)).Count
Check 'stuck process list (guard): nothing on the window''s thread asks for the process list' ($slow.Count -eq 0 -and $syncStops -eq 2) "$($slow -join ', ') sync stops: $syncStops (only Exit and the diagnostics run may wait)"
}

# ---- every hide and show is logged with its reason; a window hidden by something else comes back
if (Test-FilterMatchesAny @('pill hidden: the log names the reason, and when it shows again', 'pill hidden by something else: it comes back and the log says so')) {
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Set-PillHidden', 'Repair-PillVisibility', 'Write-PillState', 'Write-Log' }, $true)) { . ([scriptblock]::Create($f.Extent.Text)) }
$phSave = @{ AppDir = $script:AppDir; LogPath = $script:LogPath; Pills = $script:Pills }
$script:AppDir = Join-Path $Root 'pill-hidden'; [void](New-Item -ItemType Directory -Path $script:AppDir -Force)
$script:LogPath = Join-Path $script:AppDir 'widget.log'; $script:PillStatePath = Join-Path $script:AppDir 'pill-state'
$phWin = New-Object Windows.Window -Property @{ Width = 10; Height = 10; Left = -4000; Top = -4000; ShowInTaskbar = $false; ShowActivated = $false; WindowStyle = 'None' }
$phWin.Show(); $ph = @{ Hwnd = (New-Object Windows.Interop.WindowInteropHelper $phWin).Handle; Hidden = $false; Primary = $true; HiddenAt = $null }
$script:Pills = @($ph); function Start-Refresh { }
try {
    Set-PillHidden $ph $true 'a full-screen window is in front (process game, window class Full)'
    $s1 = [IO.File]::ReadAllText($script:PillStatePath) | ConvertFrom-Json
    Set-PillHidden $ph $false
    $s2 = [IO.File]::ReadAllText($script:PillStatePath) | ConvertFrom-Json; $lg = [IO.File]::ReadAllText($script:LogPath)
    Check 'pill hidden: the log names the reason, and when it shows again' ($lg -match 'pill hidden: a full-screen window is in front \(process game, window class Full\)' -and $lg -match 'pill shown: .*hidden for \d+ s' -and -not $s1.visible -and $s2.visible -and $s2.hwnd -eq $ph.Hwnd.ToInt64()) $lg
    [void][UsageWidget.Native]::ShowWindow($ph.Hwnd, 0); Repair-PillVisibility $ph
    Check 'pill hidden by something else: it comes back and the log says so' ([UsageWidget.Native]::IsWindowVisible($ph.Hwnd) -and [IO.File]::ReadAllText($script:LogPath) -match 'its window was hidden although') ''
} finally { $phWin.Close(); Remove-Item function:Start-Refresh; foreach ($k in $phSave.Keys) { Set-Variable -Scope Script -Name $k -Value $phSave[$k] } }
}

# ---- watchdog: a pill that stays hidden with no full-screen window in front is a fault
if (Test-FilterMatchesAny @('watchdog: hidden pill, no full-screen window -> shown again', 'watchdog: hidden pill that will not show -> replace', 'watchdog: hidden behind a full-screen window, visible or not ours -> nothing', 'watchdog: a real hidden window is found and shown again', 'watchdog: 1 alarm line per fault, for a monitoring tool', 'watchdog: scores older than an hour -> 1 alarm until they are fresh', 'watchdog: the full-screen rule has the widget''s own shell lists', 'watchdog: the process list has a time limit')) {
foreach ($f in $wdAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Repair-HiddenPill', 'Show-PillWindow', 'Get-PillView', 'Initialize-WatchdogNative', 'Write-WatchdogAlarm', 'Write-WatchdogLog', 'Test-ScoresStale' }, $true)) { . ([scriptblock]::Create($f.Extent.Text)) }
$wh = Join-Path $Root 'wd-hidden'; [void](New-Item -ItemType Directory -Path $wh -Force); $ps1 = Join-Path $wh 'pill-state'
$realWin = New-Object Windows.Window -Property @{ Width = 10; Height = 10; Left = -4000; Top = -4000; ShowInTaskbar = $false; ShowActivated = $false; WindowStyle = 'None' }
$realWin.Show(); $realH = (New-Object Windows.Interop.WindowInteropHelper $realWin).Handle
[void][UsageWidget.Native]::ShowWindow($realH, 0); Initialize-WatchdogNative
$seen = @([UsageWidgetWatchdog.Native]::Visible($realH.ToInt64()), ((Get-PillView $realH.ToInt64() @($PID)).visible), ($null -eq (Get-PillView $realH.ToInt64() @(1))))
Show-PillWindow $realH.ToInt64(); $realWin.Dispatcher.Invoke([Action] { }, 'ApplicationIdle')
Check 'watchdog: a real hidden window is found and shown again' (-not $seen[0] -and -not $seen[1] -and $seen[2] -and (Get-PillView $realH.ToInt64() @($PID)).visible) "$seen"
$realWin.Close()
[IO.File]::WriteAllText($ps1, '{"v":1,"hwnd":5,"visible":false}')
$script:WdShown = 0; $script:WdView = { @{ visible = $script:WdShown -gt 0; fullscreen = $false } }
function Get-PillView { & $script:WdView }
function Show-PillWindow { $script:WdShown++ }
$r1 = Repair-HiddenPill $ps1 @(1) 0.05 20
Check 'watchdog: hidden pill, no full-screen window -> shown again' ($r1 -eq 'shown' -and $script:WdShown -eq 1) $r1
$script:WdView = { @{ visible = $false; fullscreen = $false } }; $r2 = Repair-HiddenPill $ps1 @(1) 0.05 20
Check 'watchdog: hidden pill that will not show -> replace' ($r2 -eq 'replace') $r2
$script:WdShown = 0
$r3 = @(foreach ($v in @{ visible = $false; fullscreen = $true }, @{ visible = $true; fullscreen = $false }, $null) { $script:WdView = { $v }.GetNewClosure(); Repair-HiddenPill $ps1 @(1) 0.05 20 })
[IO.File]::WriteAllText($ps1, '{"v":1,"hwnd":5,"visible":true}'); $script:WdView = { throw 'a fresh "visible" needs no look' }; $r3 += Repair-HiddenPill $ps1 @(1) 0.05 20
Check 'watchdog: hidden behind a full-screen window, visible or not ours -> nothing' (($r3 -join ',') -eq 'none,none,none,none' -and $script:WdShown -eq 0) ($r3 -join ',')
$waSave = $script:AppDir; $script:AppDir = $wh
try {
    Write-WatchdogAlarm 'pill-hidden' 'hidden for over 60 s with no full-screen window in front' 'shown again'
    $al = @([IO.File]::ReadAllLines((Join-Path $wh 'alarms.jsonl'))); $a = $al[0] | ConvertFrom-Json
    Check 'watchdog: 1 alarm line per fault, for a monitoring tool' ($al.Count -eq 1 -and $a.kind -eq 'pill-hidden' -and $a.action -eq 'shown again' -and "$($al[0])" -match '"at":"\d{4}-\d\d-\d\dT[\d:]{8}Z"' -and [IO.File]::ReadAllText((Join-Path $wh 'watchdog.log')) -match 'ALARM pill-hidden') $al[0]
} finally { $script:AppDir = $waSave }
$sc = Join-Path $wh 'day-scores.json'; $sm = Join-Path $wh 'scores-stale'; $s0 = Test-ScoresStale $sc $sm
[IO.File]::WriteAllText($sc, '{}'); (Get-Item $sc).LastWriteTimeUtc = [DateTime]::UtcNow.AddHours(-2)
$sr = @($s0, (Test-ScoresStale $sc $sm), (Test-ScoresStale $sc $sm)); (Get-Item $sc).LastWriteTimeUtc = [DateTime]::UtcNow; $sr += Test-ScoresStale $sc $sm
(Get-Item $sc).LastWriteTimeUtc = [DateTime]::UtcNow.AddHours(-2); $sr += Test-ScoresStale $sc $sm
Check 'watchdog: scores older than an hour -> 1 alarm until they are fresh' (($sr -join ',') -eq 'False,True,False,False,True') ($sr -join ',')
$lists = { param($text, $name) (([regex]::Matches(([regex]::Match($text, "(?s)$name = \{(.*?)\};").Groups[1].Value -replace '//[^\n]*', ''), '"[^"]+"') | ForEach-Object { $_.Value }) -join ',') }
$wdText = [IO.File]::ReadAllText((Join-Path $Dir 'watchdog.ps1'))
Check 'watchdog: the full-screen rule has the widget''s own shell lists' ((& $lists $wdText 'ShellClasses') -and (& $lists $wdText 'ShellClasses') -eq (& $lists $src 'ShellClasses') -and (& $lists $wdText 'ShellProcesses') -eq (& $lists $src 'ShellProcesses')) (& $lists $wdText 'ShellProcesses')
Check 'watchdog: the process list has a time limit' (@([regex]::Matches($wdText, 'Get-CimInstance ')).Count -eq @([regex]::Matches($wdText, 'Get-CimInstance [^\n]*-OperationTimeoutSec \d+')).Count) ''
}
$pillR = New-Object UsageWidget.RECT; $pillR.Left = 1130; $pillR.Top = 822; $pillR.Right = 1251; $pillR.Bottom = 857
$barR = New-Object UsageWidget.RECT; $barR.Left = 0; $barR.Top = 816; $barR.Right = 1536; $barR.Bottom = 864
$menuR = New-Object UsageWidget.RECT; $menuR.Left = 1000; $menuR.Top = 500; $menuR.Right = 1300; $menuR.Bottom = 850
$otherR = New-Object UsageWidget.RECT; $otherR.Left = 1536; $otherR.Top = 816; $otherR.Right = 3072; $otherR.Bottom = 864
Check 'taskbar click: a taskbar raised over a pill is detected' ([UsageWidget.Native]::TaskbarCovers([string[]]@('#32768', 'Shell_TrayWnd'), [UsageWidget.RECT[]]@($menuR, $barR), $pillR)) ''
Check 'taskbar click: menus over a pill and other monitors'' taskbars are left alone' (-not [UsageWidget.Native]::TaskbarCovers([string[]]@('#32768', 'Shell_SecondaryTrayWnd'), [UsageWidget.RECT[]]@($menuR, $otherR), $pillR)) ''
Check 'full screen: a game, video or the lock screen still hides them' (-not [UsageWidget.Native]::IsShellSurface('UnityWndClass', 'game') -and -not [UsageWidget.Native]::IsShellSurface('Chrome_WidgetWin_1', 'chrome') -and -not [UsageWidget.Native]::IsShellSurface('Windows.UI.Core.CoreWindow', 'LockApp')) ''
$inR = New-Object UsageWidget.RECT; $inR.Left = 1100; $inR.Top = 400; $inR.Right = 1400; $inR.Bottom = 857
Check 'pinned card: a click outside the pills and the card closes it' ([UsageWidget.Native]::ClickClosesCard(200, 300, [UsageWidget.RECT[]]@($pillR, $inR), $false)) ''
Check 'pinned card: a click on a pill or the card keeps it; while the menu is open or just closed none counts' (-not [UsageWidget.Native]::ClickClosesCard(1200, 840, [UsageWidget.RECT[]]@($pillR, $inR), $false) -and -not [UsageWidget.Native]::ClickClosesCard(1200, 500, [UsageWidget.RECT[]]@($pillR, $inR), $false) -and -not [UsageWidget.Native]::ClickClosesCard(200, 300, [UsageWidget.RECT[]]@($pillR, $inR), $true)) ''
# The card opens and closes on a click only (owner request 2026-12-06): no pill opens it on hover, and an open card
# never closes by itself; checked in the widget's source.
$clickOnly = @(foreach ($w in @($Widget)) { $t = Get-Content -Raw -Encoding UTF8 $w; ($t -notmatch 'Show-Card \(Get-PillBySender') -and ($t -notmatch 'HideTimer') -and ($t -notmatch 'LastPillHover') -and ($t -match 'CardPinned -and \$script:CardOwner -eq \$pp\) \{ \$script:CardPinned = \$false; Hide-Card \}') })
Check 'click only: hovering a pill never opens the card, a 2nd click on it closes it, and it never closes by itself' (($clickOnly -contains $false) -eq $false -and $clickOnly.Count -eq 1) ''
# Strip version 2 placement: managed (main pill on a version 2 strip) -> Strip.Keep, never its own slot code;
# otherwise the old placement. Get-KeptPosition and Get-TargetPosition are stubs here (no live strip is touched).
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Get-PillSpot', 'Test-PillManaged' }, $true)) { . ([scriptblock]::Create($f.Extent.Text)) }
$script:KeepCalls = 0; $script:TargetCalls = 0; $script:OnStrip = $true
function Get-KeptPosition { param($P, [int]$W, [int]$H) $script:KeepCalls++; return @{ x = 3000; y = 20; mode = 'strip'; note = $null } }
function Get-TargetPosition { param($P, [int]$W, [int]$H) $script:TargetCalls++; return @{ x = 1200; y = 830; mode = 'tray'; note = $null } }
function Test-StripBar { param([IntPtr]$Bar) return $script:OnStrip }
$psM = Get-PillSpot @{ Managed = $true; Primary = $true; Hwnd = [IntPtr]::Zero } 160 48
$kc = $script:KeepCalls; $tc = $script:TargetCalls
Check 'strip v2: a managed pill asks Strip.Keep for its spot and never runs its own slot code' ($kc -eq 1 -and $tc -eq 0 -and $psM.mode -eq 'strip' -and $psM.x -eq 3000) "keep=$kc target=$tc"
$psU = Get-PillSpot @{ Managed = $false; Primary = $true; Hwnd = [IntPtr]::Zero } 160 48
Check 'strip v2: a pill that is not managed keeps its own placement (taskbar, v1 strip)' ($script:KeepCalls -eq 1 -and $script:TargetCalls -eq 1 -and $psU.mode -eq 'tray') "keep=$($script:KeepCalls) target=$($script:TargetCalls)"
$tm1 = Test-PillManaged @{ Primary = $false; Bar = [IntPtr]1 }
$script:OnStrip = $false; $tm2 = Test-PillManaged @{ Primary = $true; Bar = [IntPtr]1 }
$script:OnStrip = $true; $tm3 = Test-PillManaged @{ Primary = $true; Bar = [IntPtr]::Zero }
Check 'strip v2: pills on other taskbars, on the taskbar, or without a version 2 host are not managed' (-not $tm1 -and -not $tm2 -and -not $tm3) "$tm1 $tm2 $tm3"
Remove-Item function:Get-KeptPosition, function:Get-TargetPosition, function:Test-StripBar
$upSrc = ($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Update-PillPlacement', 'Complete-Drag', 'Remove-Pill', 'Stop-Widget', 'New-Pill' }, $true) | ForEach-Object { $_.Extent.Text }) -join "`n"
Check 'strip v2: the main pill joins with its product id, leaves otherwise; managed it is only raised (NOMOVE), never moved to its own slot' ($upSrc -match 'Strip\]::Join\(\$P\.Hwnd, \$script:ProductKey\) \} else \{ \[SolarityWidgets\.Strip\]::Leave\(\$P\.Hwnd\)' -and $upSrc -match '\$t = Get-PillSpot \$P \$w \$h' -and $upSrc -match 'SetWindowPos\(\$P\.Hwnd, \[IntPtr\]\(-1\), 0, 0, 0, 0, 0x13\)') ''
Check 'strip v2: a drag tells the host (Dragging), a managed drop saves the order (Dropped) and no position' ($upSrc -match 'pill\.Managed\) \{ \[SolarityWidgets\.Strip\]::Dragging\(' -and $upSrc -match '(?s)if \(\$P\.Managed\) \{\s+\[SolarityWidgets\.Strip\]::Dropped\(\$P\.Hwnd\).*?return\s+\}\s+\$r = Get-WinRect \$P\.Hwnd\s+\$script:Settings\.placement = ''manual''') ''
Check 'strip v2: a removed pill and Exit leave the host''s layout' ($upSrc -match 'Remove-Pill[\s\S]*Strip\]::Leave\(\$P\.Hwnd\)' -and $upSrc -match 'foreach \(\$p in @\(\$script:Pills\)\) \{ try \{ \[SolarityWidgets\.Strip\]::Leave\(\$p\.Hwnd\)') ''
Check 'strip v2: the widget joins as pantheon (its ProductKey)' ($src1 -match "\`$script:ProductKey\s+=\s+'pantheon'") ''

# ---- no reading: the pill says why and that it retries, never a bare "unavailable"
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-NoReadingText' }, $true)) { . ([scriptblock]::Create($f.Extent.Text)) }
$nr = @{
    'http_429' = (Get-NoReadingText ([pscustomobject]@{ error = [pscustomobject]@{ code = 'http_429' } }) $null)
    'auth_expired' = (Get-NoReadingText ([pscustomobject]@{ error = [pscustomobject]@{ code = 'auth_expired' } }) $null)
    'http_503' = (Get-NoReadingText ([pscustomobject]@{ error = [pscustomobject]@{ code = 'http_503' } }) $null)
    'network' = (Get-NoReadingText ([pscustomobject]@{ error = [pscustomobject]@{ code = 'network' } }) $null)
    'timeout' = (Get-NoReadingText $null 'The local collector timed out.')
    'none' = (Get-NoReadingText $null $null)
    'antigravity_closed' = (Get-NoReadingText ([pscustomobject]@{ error = [pscustomobject]@{ code = 'antigravity_closed' } }) $null) }
Check 'no reading: rate limit, sign-in, outage, offline and timeout each named; none says unavailable' ($nr['http_429'] -match 'rate limited' -and $nr['auth_expired'] -match 'sign in' -and $nr['http_503'] -match 'retrying' -and $nr['network'] -match 'offline' -and $nr['timeout'] -match 'retrying' -and $nr['antigravity_closed'] -eq 'open Antigravity' -and @($nr.Values | Where-Object { $_ -match 'unavailable' -or -not $_ }).Count -eq 0) (($nr.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '; ')

# ---- an old reading: the pill's short line says how old it is, so dimmed numbers never pass for current ones
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Get-StaleSubText', 'Format-Age', 'ConvertTo-UtcTime' }, $true)) { . ([scriptblock]::Create($f.Extent.Text)) }
$stNow = [DateTime]::new(2026, 12, 7, 18, 0, 0, [DateTimeKind]::Utc)
$stOld = Get-StaleSubText ([pscustomobject]@{ fetched_at = '2026-12-07T15:00:00Z' }) $stNow
$stNew = Get-StaleSubText ([pscustomobject]@{ fetched_at = '2026-12-07T17:59:40Z' }) $stNow
$stNone = Get-StaleSubText ([pscustomobject]@{ fetched_at = $null }) $stNow
Check 'old reading: the pill says how old it is (3 h), nothing for a fresh one or one with no time' ($stOld -match '^old .* 3h 0m ago$' -and $stNew -eq '' -and $stNone -eq '') "old=$stOld new=$stNew none=$stNone"

# ---- settings.json reloads live: a hand edit applies at the next refresh; a broken edit keeps the last good settings
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'Get-SettingsStamp', 'Read-SettingsFile', 'Update-SettingsFromFile', 'Save-Settings' }, $true)) { . ([scriptblock]::Create($f.Extent.Text)) }
$rlDir = Join-Path $Root 'reload'; [void](New-Item -ItemType Directory -Path $rlDir -Force)
$saveAppDir = $script:AppDir; $script:AppDir = $rlDir; $script:LogPath = Join-Path $rlDir 'widget.log'
$script:SettingsPath = Join-Path $rlDir 'settings.json'; $script:DefaultPollSeconds = 120; $script:Pills = @()
$script:DefaultUsageUrl = 'https://olympus-pantheon.up.railway.app/#settings'; $script:UsageUrl = $script:DefaultUsageUrl
$script:Placed = 0; function Update-Placement { $script:Placed++ }
$script:PollTimer = [pscustomobject]@{ Interval = [TimeSpan]::FromSeconds(120) }
$rlAt = [DateTime]::UtcNow.AddMinutes(-10)
function Set-RlFile([string]$Text) { [IO.File]::WriteAllText($script:SettingsPath, $Text, $utf8); $script:rlAt = $script:rlAt.AddSeconds(5); [IO.File]::SetLastWriteTimeUtc($script:SettingsPath, $script:rlAt) }
Set-RlFile '{"v":2,"poll":120}'
$script:Settings = ConvertTo-Settings (Read-JsonFile $script:SettingsPath) 120; $script:SettingsStamp = Get-SettingsStamp $script:SettingsPath; $script:SettingsError = ''
$rl0 = Update-SettingsFromFile
Set-RlFile '{"v":2,"poll":300,"compact":true}'
$rl1 = Update-SettingsFromFile
Check 'reload: an unchanged settings.json is not read again' (-not $rl0) "changed=$rl0"
Check 'reload: a hand edit applies at the next refresh (poll timer, compact pill placed again)' ($rl1 -and $script:Settings.poll -eq 300 -and $script:Settings.compact -and $script:PollTimer.Interval.TotalSeconds -eq 300 -and $script:Placed -eq 1) "poll=$($script:Settings.poll) compact=$($script:Settings.compact) placed=$($script:Placed)"
Set-RlFile '{"v":2,"poll":'
$rl2 = Update-SettingsFromFile
$rl3 = Update-SettingsFromFile
Check 'reload: a broken edit keeps the last good settings and says why, file left as is' ($rl2 -and $script:Settings.poll -eq 300 -and $script:SettingsError -match '^settings\.json could not be read: .*still using the last good settings' -and [IO.File]::ReadAllText($script:SettingsPath) -eq '{"v":2,"poll":' -and -not (Test-Path ($script:SettingsPath + '.corrupt'))) $script:SettingsError
Check 'reload: a broken file is read again next round, logged once' (-not $rl3 -and $script:SettingsStamp -eq [DateTime]::MaxValue -and @(Get-Content (Join-Path $rlDir 'widget.log') -ErrorAction SilentlyContinue | Where-Object { $_ -match 'could not be read' }).Count -eq 1) "again=$rl3"
Set-RlFile '{"v":2,"poll":60,"olympus_url":" https://team.example.test/api/mcp ","dashboard_url":"https://dash.example.test/api/scores/today","seats_file":" team-seats.json "}'
$rl4 = Update-SettingsFromFile
Check 'reload: fixing the file clears the message and applies it' ($rl4 -and $script:SettingsError -eq '' -and $script:Settings.poll -eq 60 -and $script:PollTimer.Interval.TotalSeconds -eq 60) "err=$($script:SettingsError)"
$savedUsageUrl = $script:UsageUrl
Set-RlFile '{oops'
[void](Update-SettingsFromFile)
Save-Settings
$rl5 = Update-SettingsFromFile
$savedJson = Get-Content $script:SettingsPath -Raw | ConvertFrom-Json
Check 'reload: a menu change over a broken file keeps it as .corrupt and is not reloaded as an edit' ((Test-Path ($script:SettingsPath + '.corrupt')) -and $script:SettingsError -eq '' -and -not $rl5 -and ($savedJson.poll -eq 60)) "reloaded=$rl5"
Check 'settings: custom olympus_url, dashboard_url and seats_file survive Save-Settings and update the token-page origin' (
    $savedUsageUrl -eq 'https://team.example.test/#settings' -and
    $savedJson.olympus_url -eq 'https://team.example.test/api/mcp' -and
    $savedJson.dashboard_url -eq 'https://dash.example.test/api/scores/today' -and
    $savedJson.seats_file -eq 'team-seats.json' -and
    (Get-UsagePageUrl 'http://remote.example.test/api/mcp' $script:DefaultUsageUrl) -eq $script:DefaultUsageUrl -and
    (Get-UsagePageUrl 'http://localhost:8080/api/mcp' $script:DefaultUsageUrl) -eq 'http://localhost:8080/#settings') "$savedUsageUrl | $($savedJson.olympus_url) | $($savedJson.seats_file)"
$script:AppDir = $saveAppDir; $script:LogPath = Join-Path $Root 'widget.log'
Remove-Item function:Update-Placement

# ---- --render: PNGs of every fixture, nothing written to the real widget folder
$saveLad = $env:LOCALAPPDATA
$brXaml = [regex]::Match($src1, '(?s)<MenuItem x:Name="MenuAbout".*?<MenuItem x:Name="MenuExit"').Value
Check 'brand: the menu has "by Solarity AI" right before Exit, opening https://solarityai.com' ($brXaml -match 'x:Name="MenuBrand"' -and $src1 -match "(?m)^\`$script:BrandUrl\s*=\s*'https://solarityai\.com'" -and $src1 -match "\`$m\.MenuBrand\.add_Click\(\{ try \{ Start-Process \`$script:BrandUrl" -and $src1 -match "'by Solarity AI ' \+ \[char\]0x00B7 \+ ' solarityai\.com'") ''
# No pink, magenta or rose anywhere (the owner's rule): every colour in the widget and its Pantheon view has a hue
# outside 285-355 degrees, or is nearly grey (saturation 0.2 or less). #FF8FA3, #BE123C and #F43F5E count as pink.
Add-Type -AssemblyName System.Drawing
$pinkOf = { param($h) $c = [Drawing.ColorTranslator]::FromHtml('#' + $h.Substring($h.Length - 6)); $c.GetSaturation() -gt 0.2 -and $c.GetHue() -ge 285 -and $c.GetHue() -lt 355 }
$pinkSrc = $src1 + (Get-Content (Join-Path $Dir 'pantheon-view.ps1') -Raw)
$pinkHits = @([regex]::Matches($pinkSrc, "#(?:[0-9A-Fa-f]{2})?[0-9A-Fa-f]{6}(?![0-9A-Fa-f])") | ForEach-Object { $_.Value } | Sort-Object -Unique | Where-Object { & $pinkOf $_ })
Check 'no pink, magenta or rose colour in the widget or its Pantheon view (the samples #FF8FA3 and #BE123C are caught)' ($pinkHits.Count -eq 0 -and (& $pinkOf '#FF8FA3') -and (& $pinkOf '#BE123C')) ($pinkHits -join ', ')

if (Test-FilterMatchesAny @(
    '--render --scales 100,125: 46 PNGs (pill x3 scales and card x2 scales per fixture, plus the menu x2 scales, both themes) and render.txt',
    '--render: the menu renders in both themes (menu-dark-125.png, menu-light-100.png)',
    '--render: pill strip (the 34 DIP pill and 6.5 DIP above and below) 47-48 px tall at 100% and 94-95 at 200%, card 1536 x 872 DIP at 100% (the whole 1536x872 work area; the PNG adds 28 shadow + 12 wallpaper) and 1970 px at 125%',
    '--render: card-sizes.txt lists 8 cards; the 6 with readings are exactly 1536 x 872 DIP (short and long content alike); none clipped',
    '--render --monitor 2560x1440 --scales 100,150: 2560 x 1352 DIP (the work area) on the 6 cards with readings, 2 columns, 3900 px at 150%, none clipped',
    '--render: pace breakdown rows 1 blank line apart (>= 1.8 x line height top to top) at 1536x960 and 2560x1440',
    'TC-280 --render: the laptop card (1536x960) still shows the pace breakdown for the details fixture in both themes',
    '--render: no text on the card cut with an ellipsis at 1536x960 or 2560x1440',
    '--render: nothing written to the widget folder in LOCALAPPDATA')) {
$rdOut = Join-Path $Root 'render'; $rdLad = Join-Path $Root 'render-lad'; [void](New-Item -ItemType Directory -Path $rdLad -Force)
try { $env:LOCALAPPDATA = $rdLad; $rdText = Invoke-Child powershell.exe @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $Widget, '--render', $rdOut, '--scales', '100,125'); $rdExit = $LASTEXITCODE } finally { $env:LOCALAPPDATA = $saveLad }
$rdPngs = @(Get-ChildItem -Path $rdOut -Filter *.png -ErrorAction SilentlyContinue)
$rdTxt = $(if (Test-Path (Join-Path $rdOut 'render.txt')) { (Get-Content (Join-Path $rdOut 'render.txt') -Raw).Trim() } else { '' })
Check '--render --scales 100,125: 46 PNGs (pill x3 scales and card x2 scales per fixture, plus the menu x2 scales, both themes) and render.txt' ($rdExit -eq 0 -and $rdPngs.Count -eq 46 -and $rdTxt -eq '46 images') "exit=$rdExit pngs=$($rdPngs.Count) txt=$rdTxt $($rdText -join ' ')"
Check '--render: the menu renders in both themes (menu-dark-125.png, menu-light-100.png)' ((Test-Path (Join-Path $rdOut 'menu-dark-125.png')) -and (Test-Path (Join-Path $rdOut 'menu-light-100.png'))) ''
$rdDims = @{}
foreach ($n in 'pill-dark-sample-100.png', 'pill-light-sample-200.png', 'card-dark-details-125.png', 'card-light-sample-100.png') {
    $pth = Join-Path $rdOut $n
    if (Test-Path $pth) { $im = [Drawing.Image]::FromFile($pth); try { $rdDims[$n] = @($im.Width, $im.Height) } finally { $im.Dispose() } }
}
$okDims = $rdDims.Count -eq 4 -and $rdDims['pill-dark-sample-100.png'][1] -in 47, 48 -and $rdDims['pill-light-sample-200.png'][1] -in 94, 95 -and $rdDims['card-light-sample-100.png'][0] - 40 -eq 1536 -and $rdDims['card-light-sample-100.png'][1] - 40 -eq 872 -and $rdDims['card-dark-details-125.png'][0] -in 1969, 1970, 1971
Check '--render: pill strip (the 34 DIP pill and 6.5 DIP above and below) 47-48 px tall at 100% and 94-95 at 200%, card 1536 x 872 DIP at 100% (the whole 1536x872 work area; the PNG adds 28 shadow + 12 wallpaper) and 1970 px at 125%' $okDims (($rdDims.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value -join 'x')" }) -join '; ')
$rdSizes = $(if (Test-Path (Join-Path $rdOut 'card-sizes.txt')) { @(Get-Content (Join-Path $rdOut 'card-sizes.txt')) } else { @() })
$rdData = @($rdSizes | Where-Object { $_ -notmatch '^card-\w+-signin:' })
Check '--render: card-sizes.txt lists 8 cards; the 6 with readings are exactly 1536 x 872 DIP (short and long content alike); none clipped' ($rdSizes.Count -eq 8 -and $rdData.Count -eq 6 -and @($rdData | Where-Object { $_ -match ': 1536 x 872 DIP,' }).Count -eq 6 -and @($rdSizes | Where-Object { $_ -match 'CLIPPED' }).Count -eq 0) ($rdSizes -join '; ')
$rdWide = Join-Path $Root 'render-wide'
try { $env:LOCALAPPDATA = $rdLad; [void](Invoke-Child powershell.exe @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $Widget, '--render', $rdWide, '--monitor', '2560x1440', '--work-area', '2560x1352', '--scales', '100,150')) } finally { $env:LOCALAPPDATA = $saveLad }
$rdW = @(Get-Content (Join-Path $rdWide 'card-sizes.txt') -ErrorAction SilentlyContinue)
$rdWpx = @(foreach ($n in 'card-dark-sample-100.png', 'card-dark-sample-150.png') { $pth = Join-Path $rdWide $n; $(if (Test-Path $pth) { $im = [Drawing.Image]::FromFile($pth); try { $im.Width } finally { $im.Dispose() } } else { 0 }) })
Check '--render --monitor 2560x1440 --scales 100,150: 2560 x 1352 DIP (the work area) on the 6 cards with readings, 2 columns, 3900 px at 150%, none clipped' ($rdWpx[0] - 40 -in 2560, 2561 -and $rdWpx[1] -in 3899, 3900, 3901 -and @($rdW | Where-Object { $_ -match '2560 x 1352 DIP, 2 column' }).Count -eq 6 -and @($rdW | Where-Object { $_ -match 'CLIPPED' }).Count -eq 0) "px=$($rdWpx -join ','); $($rdW -join '; ')"
# Pace breakdown: a blank line between rows (the next row starts at least 1.8 lines below the previous row's last
# line), still shown on the laptop card for the fixture that has one, and no text cut with an ellipsis.
$rdAll = @($rdSizes) + @($rdW)
$rdGapBad = @($rdAll | Where-Object { $_ -match 'closest ([\d.]+) x line height' -and [double]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture) -lt 1.8 })
$rdGapN = @($rdAll | Where-Object { $_ -match 'closest [\d.]+ x line height' }).Count
Check '--render: pace breakdown rows 1 blank line apart (>= 1.8 x line height top to top) at 1536x960 and 2560x1440' ($rdAll.Count -eq 16 -and $rdGapN -ge 4 -and $rdGapBad.Count -eq 0) "rows checked on $rdGapN cards; bad: $($rdGapBad -join '; ')"
$rdShown = @(foreach ($th in 'dark', 'light') { @($rdSizes | Where-Object { $_ -match "^card-$th-details`: .*pace rows ([2-9]|\d\d)" }).Count })
Check 'TC-280 --render: the laptop card (1536x960) still shows the pace breakdown for the details fixture in both themes' (@($rdShown | Where-Object { $_ -ne 1 }).Count -eq 0) ($rdSizes -join '; ')
$rdTrim = @($rdAll | Where-Object { $_ -match 'TRIMMED' })
Check '--render: no text on the card cut with an ellipsis at 1536x960 or 2560x1440' ($rdTrim.Count -eq 0) ($rdTrim -join '; ')
Check '--render: nothing written to the widget folder in LOCALAPPDATA' (@(Get-ChildItem -Path $rdLad -Force).Count -eq 0) ''
}

# ---- --probe: 1 collector run with its diagnostics, as JSON
if (Test-FilterMatchesAny @(
    '--probe: reading, exit code, time, diag: and warn: lines in the JSON, exit 0',
    '--probe: a broken settings.json is reported, never renamed',
    '--probe: a failed collector exits 5 and the report goes to stdout without a file')) {
$pbDir = Join-Path $Root 'probe'; [void](New-Item -ItemType Directory -Path $pbDir -Force)
Copy-Item -LiteralPath $Widget -Destination (Join-Path $pbDir 'pantheon-widget.ps1')
foreach ($helper in 'pantheon-view.ps1', 'pantheon-alerts.ps1') { Copy-Item -LiteralPath (Join-Path $Dir $helper) -Destination $pbDir }
$fakeCollector = @'
param([switch]$Force, [switch]$Diagnostics)
$r = (Get-Date).ToUniversalTime().AddDays(2).ToString('yyyy-MM-ddTHH:mm:ssZ')
[Console]::Out.Write((ConvertTo-Json -Depth 5 -InputObject ([ordered]@{ schema_version = 1; status = 'ok'; source = 'live'; stale = $false; plan = 'pro'; fetched_at = $r
    weekly = [ordered]@{ used = 42.0; left = 58.0; window_seconds = 604800; resets_at = $r }; session = $null; scoped = @(); error = $null })))
[Console]::Error.WriteLine('warn: cache not saved: disk full')
if ($Diagnostics) { [Console]::Error.WriteLine('diag: http_calls=1 cache=miss source=live status=ok exit=0') }
exit ([int]$env:PROBE_FAKE_EXIT)
'@
[IO.File]::WriteAllText((Join-Path $pbDir 'pantheon-usage.ps1'), $fakeCollector, (New-Object Text.UTF8Encoding($true)))
$pbLad = Join-Path $Root 'probe-lad'; [void](New-Item -ItemType Directory -Path (Join-Path $pbLad 'PantheonWidget') -Force)
[IO.File]::WriteAllText((Join-Path $pbLad 'PantheonWidget\settings.json'), '{"poll":', $utf8)
$pbOut = Join-Path $pbDir 'probe.json'
try {
    $env:LOCALAPPDATA = $pbLad; $env:PROBE_FAKE_EXIT = '0'
    [void](Invoke-Child powershell.exe @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $pbDir 'pantheon-widget.ps1'), '--probe', $pbOut)); $pbExit = $LASTEXITCODE
    $env:PROBE_FAKE_EXIT = '3'
    $pbStdout = (Invoke-Child powershell.exe @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $pbDir 'pantheon-widget.ps1'), '--probe')) -join "`n"; $pbExit2 = $LASTEXITCODE
} finally { $env:LOCALAPPDATA = $saveLad; Remove-Item Env:\PROBE_FAKE_EXIT -ErrorAction SilentlyContinue }
$pb = $null; try { $pb = Get-Content $pbOut -Raw | ConvertFrom-Json } catch { }
Check '--probe: reading, exit code, time, diag: and warn: lines in the JSON, exit 0' ($pbExit -eq 0 -and $null -ne $pb -and $pb.product -eq 'pantheon' -and $pb.collector_exit -eq 0 -and $null -ne $pb.collector_seconds -and $pb.weekly.used -eq 42 -and $pb.weekly.resets_in_seconds -gt 0 -and $pb.diagnostics.http_calls -eq '1' -and @($pb.warnings).Count -eq 1 -and $pb.status -eq 'ok') "exit=$pbExit json=$(if ($pb) { ($pb | ConvertTo-Json -Compress -Depth 4).Substring(0, 200) })"
Check '--probe: a broken settings.json is reported, never renamed' ($null -ne $pb -and $pb.settings_error -match 'could not be read' -and -not (Test-Path (Join-Path $pbLad 'PantheonWidget\settings.json.corrupt'))) "$($pb.settings_error)"
Check '--probe: a failed collector exits 5 and the report goes to stdout without a file' ($pbExit2 -eq 5 -and $pbStdout -match '"collector_exit":\s*3') "exit=$pbExit2"
}

# ---- start-up smoke: the real widget starts as install.ps1 starts it, logs "started v" and stays running.
# v1.9.0 + #184 died at once (Get-CardLayout called with 2 of its 4 sizes threw before the first log line); the
# function tests and --render never run Start-Widget. Own app name (mutex, folder) so an installed widget can't
# collide, a Pantheon-schema fake collector, and a fake LOCALAPPDATA.
if (Test-FilterMatchesAny @('start-up: the widget logs "started v" within 45 s and stays running 5 s later with no runtime errors')) {
$suDir = Join-Path $Root 'startup'; [void](New-Item -ItemType Directory -Path $suDir -Force)
# Concurrent test runs share the Windows session, so each needs a distinct widget mutex.
$suName = 'PantheonWidgetSmokeTest' + [Guid]::NewGuid().ToString('N')
$suSrc = [IO.File]::ReadAllText($Widget) -replace "(?m)^(\`$script:AppName\s*=\s*)'[^']+'", "`$1'$suName'"
$suFakeCollector = @'
param([switch]$Force)
$now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
[Console]::Out.Write((ConvertTo-Json -Depth 9 -Compress -InputObject ([ordered]@{
    schema_version = 1; status = 'ok'; message = ''; scoresStatus = 'no_token'; scoresMessage = ''
    seats = @([ordered]@{
        id = 'alpha'; seatId = 'alpha'; tool = 'claude'; name = 'Alpha'; machine = 'Test'
        weekly = 42; weeklyWhole = $true; fiveHour = 15; fiveHourWhole = $true
        activeLimit = 'all'; weeklyAll = [ordered]@{ used = 42; whole = $true; reset = ($now + 172800) }; weeklyFable = $null
        pace2h = 0.5; pace2hPartial = $false; pace24h = 0.5
        last6h = 3.0; last24h = 12.0; last6hNote = ''; last24hNote = ''
        reset = ($now + 172800); sessionReset = ($now + 7200); lastRead = ($now - 30)
        redeemableResets = [ordered]@{ status = 'unreadable'; count = $null; expiresAt = $null; source = 'test' }
        subscription = $null; score = $null; stale = $false; staleCause = $null
        history = @([ordered]@{ t = ($now - 30); p = 42 }); historyAll = @([ordered]@{ t = ($now - 30); p = 42 }); historyFable = @(); scoped = @()
    })
})))
exit 0
'@
[IO.File]::WriteAllText((Join-Path $suDir 'pantheon-widget.ps1'), $suSrc, (New-Object Text.UTF8Encoding($true)))
[IO.File]::WriteAllText((Join-Path $suDir 'pantheon-usage.ps1'), $suFakeCollector, (New-Object Text.UTF8Encoding($true)))
foreach ($helper in 'pantheon-view.ps1', 'pantheon-alerts.ps1', 'pantheon-credentials.ps1') { Copy-Item -LiteralPath (Join-Path $Dir $helper) -Destination $suDir }
$suLad = Join-Path $Root 'startup-lad'; [void](New-Item -ItemType Directory -Path $suLad -Force)
$suLog = Join-Path $suLad "$suName\widget.log"
$suProc = $null; $suStarted = $false; $suAlive = $false; $suLines = ''; $suFullLog = ''
try {
    $env:LOCALAPPDATA = $suLad
    $suProc = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -WindowStyle Hidden -PassThru -WorkingDirectory $suDir -ArgumentList @(
        '-NoProfile', '-STA', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f (Join-Path $suDir 'pantheon-widget.ps1')))
    $env:LOCALAPPDATA = $saveLad
    $suDeadline = [DateTime]::UtcNow.AddSeconds(45)
    while ([DateTime]::UtcNow -lt $suDeadline -and -not $suProc.HasExited) {
        Start-Sleep -Milliseconds 500
        if ((Test-Path -LiteralPath $suLog) -and (Get-Content -LiteralPath $suLog -Raw) -match 'started v\d') { $suStarted = $true; break }
    }
    if ($suStarted) { Start-Sleep -Seconds 5 }
    $suAlive = -not $suProc.HasExited
} finally {
    $env:LOCALAPPDATA = $saveLad
    if ($null -ne $suProc -and -not $suProc.HasExited) {
        foreach ($c in @(Get-CimInstance Win32_Process -Filter ('ParentProcessId={0}' -f $suProc.Id) -ErrorAction SilentlyContinue)) { Stop-Process -Id $c.ProcessId -Force -ErrorAction SilentlyContinue }
        Stop-Process -Id $suProc.Id -Force -ErrorAction SilentlyContinue
    }
    if (Test-Path -LiteralPath $suLog) {
        $suFullLog = [IO.File]::ReadAllText($suLog)
        $suLines = (@(Get-Content -LiteralPath $suLog) | Select-Object -Last 6) -join ' | '
    }
}
Check 'start-up: the widget logs "started v" within 45 s and stays running 5 s later with no runtime errors' (
    $suStarted -and $suAlive -and $suFullLog -notmatch '(fatal|render error|refresh error|alerts error|unhandled):') (
    "started=$suStarted alive=$suAlive exit=$(if ($suProc -and $suProc.HasExited) { $suProc.ExitCode }) log: $suLines")
}

$results | Format-Table -AutoSize -Wrap | Out-String -Width 220
if ($filterPattern) { $results | Where-Object Result -eq 'PASS' | ForEach-Object { 'PASS {0}' -f $_.Check } }
# Each failure's detail on its own line, so a CI log says what failed, not only which check.
$results | Where-Object Result -eq 'FAIL' | ForEach-Object { 'FAIL detail: {0} :: {1}' -f $_.Check, $_.Detail }
$failCount = @($results | Where-Object Result -eq 'FAIL').Count
"PASS={0} FAIL={1}" -f @($results | Where-Object Result -eq 'PASS').Count, $failCount
if ($failCount -gt 0) { exit 1 }
