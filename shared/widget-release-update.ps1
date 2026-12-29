# widget-release-update.ps1: keeps one Solarity widget on this PC at its newest GitHub release.
# The widget's installer runs "-Register" at the end of every install: this script copies itself and the widget's
# settings to %LOCALAPPDATA%\Solarity\widget-updates\<widget>\ and adds the Task Scheduler task "<widget> release
# update", which runs it every hour (a missed check runs at the next sign-in or wake when the PC was off or asleep).
# A daily 00:00 task left by an older copy of this script turns hourly at the next install, which runs -Register.
# Each run asks GitHub for the repo's latest release (no sign-in needed: the repos are public). Only a release newer
# than the installed version is installed: it downloads the release zip and SHA256SUMS.txt, refuses a zip whose
# checksum does not match, unzips it and runs the widget's own installer, which keeps the user's settings. It never
# installs an older version (a build from the newest code keeps its version until the next release).
# The widget's uninstaller runs "-Unregister": the task and the folder go.
# Log: %LOCALAPPDATA%\Solarity\widget-updates\<widget>\update.log (last 500 lines kept).
# This file is the same in every Solarity widget repo; a test in each repo checks that the copies match.
#
# Usage:
#   widget-release-update.ps1 -Register -Widget "CI Widget" -Repo Solarity-AI/github-actions-monitor-widget
#                             -Asset ci-widget-windows.zip -Installer "Install CI Widget (Windows).cmd"
#                             [-OutsideVar CIW_OUTSIDE] [-SourceDir <unzipped folder>] [-Version 1.3.0] [-NoTask]
#   widget-release-update.ps1 -Run -Widget "CI Widget"       check now, install a newer release
#   widget-release-update.ps1 -Status -Widget "CI Widget"    print the installed version, the task and the last run
#   widget-release-update.ps1 -Unregister -Widget "CI Widget"
# Tests set SOLARITY_WIDGET_UPDATE_API (the releases API base), SOLARITY_WIDGET_UPDATE_HOME (instead of
# %LOCALAPPDATA%\Solarity\widget-updates), SOLARITY_WIDGET_UPDATE_NO_TASK=1 (no Task Scheduler change) and
# SOLARITY_WIDGET_UPDATE_TASK_FILE (builds the task as -Register would, writes its schedule there as JSON and
# registers nothing).
[CmdletBinding(PositionalBinding = $false)]
param(
    [switch]$Register,
    [switch]$Run,
    [switch]$Status,
    [switch]$Unregister,
    [string]$Widget,
    [string]$Repo,
    [string]$Asset,
    [string]$Installer,
    [string]$OutsideVar,
    [string]$SourceDir,
    [string]$Version,
    [switch]$NoTask,
    [Alias('h', '-help')][switch]$Help
)
if ($Help -or -not ($Register -or $Run -or $Status -or $Unregister)) {
    foreach ($line in Get-Content -LiteralPath $PSCommandPath) {
        if ($line -notmatch '^#') { break }
        [Console]::Out.WriteLine(($line -replace '^# ?', ''))
    }
    if ($Help) { exit 0 } else { exit 2 }
}
$ErrorActionPreference = 'Stop'
if (-not $Widget -or $Widget -notmatch '^[A-Za-z0-9][A-Za-z0-9 ._-]{0,60}$') {
    [Console]::Error.WriteLine('widget-release-update: -Widget needs a plain name such as "CI Widget"')
    exit 2
}

$Home0 = $env:SOLARITY_WIDGET_UPDATE_HOME
if (-not $Home0) { $Home0 = Join-Path $env:LOCALAPPDATA 'Solarity\widget-updates' }
$Slug      = ($Widget.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
$StateDir  = Join-Path $Home0 $Slug
$Config    = Join-Path $StateDir 'config.json'
$LogPath   = Join-Path $StateDir 'update.log'
$TaskName  = "$Widget release update"
$ApiBase   = $env:SOLARITY_WIDGET_UPDATE_API
if (-not $ApiBase) { $ApiBase = 'https://api.github.com/repos' }
$TaskFile  = $env:SOLARITY_WIDGET_UPDATE_TASK_FILE
$SkipTask  = $NoTask -or $env:SOLARITY_WIDGET_UPDATE_NO_TASK -eq '1' -or [bool]$TaskFile   # never touch Task Scheduler

function Write-Log([string]$Tag, [string]$Text) {
    $line = '{0} {1,-5} {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Tag, $Text
    try {
        $null = New-Item -ItemType Directory -Force -Path $StateDir
        Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8
    }
    catch { }
    $color = @{ OK = 'Green'; FAIL = 'Red'; WARN = 'Yellow' }[$Tag]; if (-not $color) { $color = 'Gray' }
    Write-Host $line -ForegroundColor $color
}

function Limit-Log {
    try {
        $all = @(Get-Content -LiteralPath $LogPath -Encoding UTF8)
        if ($all.Count -gt 500) { Set-Content -LiteralPath $LogPath -Value $all[-500..-1] -Encoding UTF8 }
    }
    catch { }
}

# "v1.10.0" or "1.10.0" -> [version] 1.10.0; anything else -> $null.
function ConvertTo-Version([string]$Text) {
    if ($Text -match '^\s*v?(\d+)\.(\d+)\.(\d+)\s*$') { return [version]('{0}.{1}.{2}' -f $Matches[1], $Matches[2], $Matches[3]) }
    return $null
}

# The version of an unzipped widget folder: the newest numbered CHANGELOG.md entry ("## 1.3.0 (2026-11-28)"), else
# $script:Version in a widget script, else Version in the C# source. '' when none is found.
function Find-SourceVersion([string]$Dir) {
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir)) { return '' }
    $log = Join-Path $Dir 'CHANGELOG.md'
    if (Test-Path -LiteralPath $log) {
        foreach ($l in Get-Content -LiteralPath $log -Encoding UTF8) {
            if ($l -match '^##\s+\[?v?(\d+\.\d+\.\d+)\]?') { return $Matches[1] }
        }
    }
    # Windows PowerShell 5.1 ignores -Include with -LiteralPath. A running installer may be writing
    # install-last.log in this same folder; only open actual source files when looking for a version.
    $files = @(Get-ChildItem -LiteralPath $Dir -Recurse -Depth 3 -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in '.ps1', '.cs' -and $_.Name -ne 'widget-release-update.ps1' } | Sort-Object FullName)
    foreach ($f in $files) {
        $t = [IO.File]::ReadAllText($f.FullName)
        $m = [regex]::Match($t, "\`$script:Version\s*=\s*'(\d+\.\d+\.\d+)'")
        if ($m.Success) { return $m.Groups[1].Value }
        $m = [regex]::Match($t, 'const\s+string\s+Version\s*=\s*"(\d+\.\d+\.\d+)"')
        if ($m.Success) { return $m.Groups[1].Value }
    }
    return ''
}

function Read-Config {
    if (-not (Test-Path -LiteralPath $Config)) { return $null }
    $raw = Get-Content -LiteralPath $Config -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($raw)) {
        Write-Log 'WARN' 'config.json is empty; ignoring it'
        return $null
    }
    try {
        $obj = $raw | ConvertFrom-Json
    }
    catch {
        Write-Log 'WARN' ("config.json could not be parsed: {0}" -f $_.Exception.Message)
        return $null
    }
    if ($null -eq $obj -or $obj -is [System.Array] -or $obj -is [string] -or $obj -is [ValueType]) {
        Write-Log 'WARN' 'config.json is not a JSON object; ignoring it'
        return $null
    }
    return $obj
}

function Save-Config($Cfg) {
    $null = New-Item -ItemType Directory -Force -Path $StateDir
    $tmp = "$Config.tmp"
    Set-Content -LiteralPath $tmp -Value ($Cfg | ConvertTo-Json -Depth 4) -Encoding UTF8
    Move-Item -LiteralPath $tmp -Destination $Config -Force
}

function Register-UpdateTask {
    $script = Join-Path $StateDir 'widget-release-update.ps1'
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $psArgs = '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -Run -Widget "{1}"' -f $script, $Widget
    # conhost --headless (Windows 10 2004 and newer) runs it without a window flashing up every hour.
    $conhost = Join-Path $env:SystemRoot 'System32\conhost.exe'
    if ([Environment]::OSVersion.Version.Build -ge 19041 -and (Test-Path -LiteralPath $conhost)) {
        $action = New-ScheduledTaskAction -Execute $conhost -Argument ('--headless "{0}" {1}' -f $ps, $psArgs)
    }
    else {
        $action = New-ScheduledTaskAction -Execute $ps -Argument ('-WindowStyle Hidden ' + $psArgs)
    }
    # Every hour, with no end, from 1 hour after this install: each PC and widget checks at its own minute of the hour,
    # so a team on one network never asks GitHub all at once (60 unsigned API calls an hour per address).
    $start = (Get-Date).AddHours(1)
    $start = $start.AddSeconds(-$start.Second).AddMilliseconds(-$start.Millisecond)
    $trigger = New-ScheduledTaskTrigger -Once -At $start -RepetitionInterval (New-TimeSpan -Hours 1)
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -MultipleInstances IgnoreNew
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $task = New-ScheduledTask -Action $action -Trigger $trigger -Settings $settings -Principal $principal `
        -Description ("Installs the newest {0} release from github.com/{1} every hour (Solarity widget release updater)." -f $Widget, $Repo)
    if ($TaskFile) {
        $t = $task.Triggers[0]
        $plan = [ordered]@{
            taskName = $TaskName; start = $t.StartBoundary; interval = $t.Repetition.Interval
            duration = $t.Repetition.Duration; startWhenAvailable = $task.Settings.StartWhenAvailable
            multipleInstances = "$($task.Settings.MultipleInstances)"; timeLimit = $task.Settings.ExecutionTimeLimit
            execute = $task.Actions[0].Execute; arguments = $task.Actions[0].Arguments
        }
        Set-Content -LiteralPath $TaskFile -Value ($plan | ConvertTo-Json) -Encoding UTF8
        return
    }
    $null = Register-ScheduledTask -TaskName $TaskName -InputObject $task -Force
}

function Get-Json([string]$Url) {
    $headers = @{ 'User-Agent' = 'solarity-widget-release-update'; 'Accept' = 'application/vnd.github+json' }
    if ($Url -like 'file:*') { return (Get-Content -LiteralPath ([uri]$Url).LocalPath -Raw -Encoding UTF8 | ConvertFrom-Json) }
    return (Invoke-RestMethod -Uri $Url -Headers $headers -TimeoutSec 60 -UseBasicParsing)
}

function Save-Url([string]$Url, [string]$Path) {
    if ($Url -like 'file:*') { Copy-Item -LiteralPath ([uri]$Url).LocalPath -Destination $Path -Force; return }
    Invoke-WebRequest -Uri $Url -OutFile $Path -Headers @{ 'User-Agent' = 'solarity-widget-release-update' } -TimeoutSec 300 -UseBasicParsing
}

# The latest release from https://github.com/<repo>/releases/latest, which redirects to .../releases/tag/<tag>.
function Get-ReleaseFromPage([string]$RepoName) {
    $req = [Net.HttpWebRequest]::Create("https://github.com/$RepoName/releases/latest")
    $req.UserAgent = 'solarity-widget-release-update'
    $req.Method = 'HEAD'
    $req.Timeout = 60000
    $resp = $req.GetResponse()
    try { $final = $resp.ResponseUri.AbsoluteUri } finally { $resp.Close() }
    if ($final -notmatch '/releases/tag/([^/?#]+)$') { throw "no release tag in $final" }
    $tag = [uri]::UnescapeDataString($Matches[1])
    $base = "https://github.com/$RepoName/releases/download/$tag"
    return [pscustomobject]@{
        tag_name = $tag; draft = $false; prerelease = $false
        assets = @([pscustomobject]@{ name = $cfg.asset; browser_download_url = "$base/$($cfg.asset)" },
                   [pscustomobject]@{ name = 'SHA256SUMS.txt'; browser_download_url = "$base/SHA256SUMS.txt" })
    }
}

try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

function Register-WidgetUpdate {
    if (-not $Version) { $Version = Find-SourceVersion $SourceDir }
    if (-not (ConvertTo-Version $Version)) { $Version = '0.0.0' }   # unknown: the next release installs
    $null = New-Item -ItemType Directory -Force -Path $StateDir
    $self = Join-Path $StateDir 'widget-release-update.ps1'
    if ($PSCommandPath -ne $self) { Copy-Item -LiteralPath $PSCommandPath -Destination $self -Force }
    $old = Read-Config
    $cfg = [ordered]@{
        widget = $Widget; repo = $Repo; asset = $Asset; installer = $Installer; outsideVar = $OutsideVar
        version = $Version; installedAt = (Get-Date).ToString('s'); lastCheck = $(if ($old) { $old.lastCheck } else { '' })
        lastResult = $(if ($old) { $old.lastResult } else { '' })
    }
    Save-Config $cfg
    if (-not $SkipTask -or $TaskFile) { Register-UpdateTask }
    if ($SkipTask -and -not $TaskFile) { Write-Log 'OK' ("$Widget {0}: registered (no task: -NoTask)" -f $Version) }
    else { Write-Log 'OK' ("$Widget {0}: hourly release check is on (task `"{1}`")" -f $Version, $TaskName) }
}

# ---------- -Register: called by the widget's installer ----------
if ($Register) {
    foreach ($p in @(@('Repo', $Repo), @('Asset', $Asset), @('Installer', $Installer))) {
        if (-not $p[1]) { [Console]::Error.WriteLine("widget-release-update: -Register needs -$($p[0])"); exit 2 }
    }
    if ($Repo -notmatch '^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$') { [Console]::Error.WriteLine('widget-release-update: -Repo must be owner/name'); exit 2 }
    for ($retry = 0; ; $retry++) {
        try {
            Register-WidgetUpdate
            break
        }
        catch {
            $cause = $_.Exception.GetBaseException()
            $detail = '{0}:{1} ({2}): {3}' -f (Split-Path -Leaf $_.InvocationInfo.ScriptName),
                $_.InvocationInfo.ScriptLineNumber, $_.InvocationInfo.Line.Trim(), $cause.Message
            if ($cause -isnot [IO.IOException] -or $retry -ge 3) {
                Write-Log 'FAIL' $detail
                exit 1
            }
            Write-Log 'WARN' ("retry {0}/3 in 2 s: {1}" -f ($retry + 1), $detail)
            Start-Sleep -Seconds 2
        }
    }
    Limit-Log
    exit 0
}

# ---------- -Unregister: called by the widget's uninstaller ----------
if ($Unregister) {
    if (-not $SkipTask) { try { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction Stop } catch { } }
    # The folder holds this running script on some paths: remove what can go, the rest goes with the next sign-in.
    if (Test-Path -LiteralPath $StateDir) { Remove-Item -LiteralPath $StateDir -Recurse -Force -ErrorAction SilentlyContinue }
    Write-Host "$Widget release updates are off (task `"$TaskName`" removed)."
    exit 0
}

$cfg = Read-Config
if (-not $cfg) {
    [Console]::Error.WriteLine("widget-release-update: $Widget is not registered here (run its installer once)")
    exit 3
}

# ---------- -Status ----------
if ($Status) {
    $task = $null
    if (-not $SkipTask) { $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue }
    $info = if ($task) { $task | Get-ScheduledTaskInfo } else { $null }
    Write-Host ("{0}: installed {1}, repo {2}" -f $Widget, $cfg.version, $cfg.repo)
    Write-Host ("task: {0}" -f $(if ($task) { "$TaskName, next run $($info.NextRunTime)" } else { 'missing' }))
    Write-Host ("last check: {0} {1}" -f $cfg.lastCheck, $cfg.lastResult)
    exit 0
}

# ---------- -Run: the hourly check ----------
$mutex = New-Object Threading.Mutex($false, "Local\SolarityWidgetReleaseUpdate-$Slug")
$owned = $false
try { $owned = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owned = $true }
if (-not $owned) { $mutex.Dispose(); Write-Log 'INFO' "$Widget`: another check is running"; exit 0 }
$rc = 0
try {
    $cfg.lastCheck = (Get-Date).ToString('s')
    $have = ConvertTo-Version $cfg.version
    if (-not $have) { $have = [version]'0.0.0' }
    try { $rel = Get-Json ('{0}/{1}/releases/latest' -f $ApiBase.TrimEnd('/'), $cfg.repo) }
    catch {
        $why = $_.Exception.Message
        if ($env:SOLARITY_WIDGET_UPDATE_API) { throw "GitHub did not answer: $why" }
        # The API allows 60 calls an hour per address without sign-in, which a shared office network can use up: the
        # release page's redirect names the newest tag, and release files have fixed download addresses.
        try { $rel = Get-ReleaseFromPage $cfg.repo }
        catch { throw "GitHub did not answer: $why; the release page neither: $($_.Exception.Message)" }
    }
    $want = ConvertTo-Version $rel.tag_name
    if (-not $want) { throw "the latest release tag '$($rel.tag_name)' is not a version" }
    if ($rel.draft -or $rel.prerelease) { throw "the latest release $($rel.tag_name) is a draft or pre-release" }
    if ($want -le $have) {
        $cfg.lastResult = "up to date ($($cfg.version), latest release $($rel.tag_name))"
        Write-Log 'OK' "$Widget`: $($cfg.lastResult)"
        return
    }
    $zipAsset = @($rel.assets | Where-Object { $_.name -eq $cfg.asset }) | Select-Object -First 1
    $sumAsset = @($rel.assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' }) | Select-Object -First 1
    if (-not $zipAsset) { throw "release $($rel.tag_name) has no $($cfg.asset)" }
    if (-not $sumAsset) { throw "release $($rel.tag_name) has no SHA256SUMS.txt: nothing installed without a checksum" }
    Write-Log 'INFO' "$Widget`: installing $($rel.tag_name) (was $($cfg.version))"

    $relDir = Join-Path $StateDir 'releases'
    $tag = ($rel.tag_name -replace '[^A-Za-z0-9._-]', '')
    $dest = Join-Path $relDir $tag
    $work = Join-Path $relDir "$tag.download"
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
    $null = New-Item -ItemType Directory -Force -Path $work
    $zip = Join-Path $work $cfg.asset
    $sums = Join-Path $work 'SHA256SUMS.txt'
    Save-Url $zipAsset.browser_download_url $zip
    Save-Url $sumAsset.browser_download_url $sums
    $expected = ''
    foreach ($l in Get-Content -LiteralPath $sums) {
        if ($l -match '^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$' -and $Matches[2] -eq $cfg.asset) { $expected = $Matches[1].ToLowerInvariant() }
    }
    if (-not $expected) { throw "SHA256SUMS.txt of $($rel.tag_name) has no line for $($cfg.asset)" }
    $actual = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $expected) { throw "the checksum of $($cfg.asset) does not match SHA256SUMS.txt: nothing installed" }
    $unz = Join-Path $work 'unzipped'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($zip, $unz)
    Get-ChildItem -LiteralPath $unz -Recurse -File | Unblock-File -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
    Move-Item -LiteralPath $unz -Destination $dest
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue

    $inst = Join-Path $dest $cfg.installer
    if (-not (Test-Path -LiteralPath $inst)) { throw "release $($rel.tag_name) has no $($cfg.installer)" }
    # The installer runs as on a double-click, but with no key to press: its output goes to the log.
    if ($cfg.outsideVar) { Set-Item -Path ("env:" + $cfg.outsideVar) -Value '1' }
    $env:SOLARITY_WIDGET_UPDATE_RUN = '1'
    # Output goes to a file, never a pipe: a widget the installer starts (or restarts after a failed install) inherits
    # the handle, and a pipe it holds open would keep this check waiting until the task's 30-minute limit.
    # A new file each run: a widget left running keeps the last one open, and old ones go when they are free.
    Get-ChildItem -LiteralPath $StateDir -Filter 'installer-output-*.txt' -ErrorAction SilentlyContinue |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
    $outFile = Join-Path $StateDir ('installer-output-{0}.txt' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    if ($inst -like '*.ps1') {
        $cmdLine = "powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$inst`" < nul > `"$outFile`" 2>&1"
    }
    else {
        $cmdLine = "call `"$inst`" < nul > `"$outFile`" 2>&1"
    }
    # Started directly and waited for by its own exit only: PowerShell's "& cmd" waits until every program that inherited
    # its output pipe closes it, which a widget left running never does.
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $env:SystemRoot 'System32\cmd.exe'
    $psi.Arguments = '/d /c "' + $cmdLine + '"'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $proc = [Diagnostics.Process]::Start($psi)
    if (-not $proc.WaitForExit(25 * 60 * 1000)) {
        try { $proc.Kill() } catch { }
        throw "the $($rel.tag_name) installer did not finish in 25 min"
    }
    $code = $proc.ExitCode
    $out = @(); if (Test-Path -LiteralPath $outFile) { $out = @(Get-Content -LiteralPath $outFile -ErrorAction SilentlyContinue) }
    foreach ($o in @($out | Select-Object -Last 15)) { Write-Log 'INFO' ("  " + "$o".TrimEnd()) }
    # A widget installer runs -Register only after a good install, so a recorded version of at least the release is
    # the proof it worked. An installer that does not register (an older release) has only its exit code.
    $after = Read-Config
    if ($after -and (ConvertTo-Version $after.version) -ge $want) { $cfg = $after }
    elseif ($code -ne 0) { throw "the $($rel.tag_name) installer failed (exit $code); the installed widget stays as it was" }
    else { $cfg.version = $want.ToString(3) }
    $cfg.lastCheck = (Get-Date).ToString('s')
    $cfg.lastResult = "installed $($rel.tag_name)"
    Write-Log 'OK' "$Widget`: installed $($rel.tag_name)"
    # Older unzipped releases go; the current one stays (an installer may run the widget from there).
    Get-ChildItem -LiteralPath $relDir -Directory | Where-Object { $_.Name -ne $tag } |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
}
catch {
    $rc = 1
    $cfg.lastResult = "failed: $($_.Exception.Message)"
    Write-Log 'FAIL' "$Widget`: $($_.Exception.Message)"
}
finally {
    try { Save-Config $cfg } catch { $null = $_ }
    Limit-Log
    try { $mutex.ReleaseMutex() } catch { $null = $_ }
    $mutex.Dispose()
}
exit $rc
