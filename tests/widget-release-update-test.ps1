# widget-release-update-test.ps1: checks the Solarity widget release updater (widget-release-update.ps1) with a fake
# GitHub release on disk: register, the hourly task it builds, up to date, install a newer release, refuse a bad
# checksum, never downgrade, find the version of a widget folder, unregister. No network, no Task Scheduler change.
# Exit 0 = all passed.
param([string]$Script = (Join-Path $PSScriptRoot 'widget-release-update.ps1'))
$ErrorActionPreference = 'Stop'
$script:fail = 0
function Check([bool]$Ok, [string]$Name) {
    if ($Ok) { Write-Host "PASS $Name" -ForegroundColor Green; return }
    Write-Host "FAIL $Name" -ForegroundColor Red; $script:fail++
    $log = Join-Path $state 'update.log'
    if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log | Select-Object -Last 6 | ForEach-Object { Write-Host "    $_" } }
}
$root = Join-Path ([IO.Path]::GetTempPath()) ("wru-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$null = New-Item -ItemType Directory -Path $root
$env:SOLARITY_WIDGET_UPDATE_HOME = Join-Path $root 'home'
$env:SOLARITY_WIDGET_UPDATE_NO_TASK = '1'
$api = Join-Path $root 'api'
$env:SOLARITY_WIDGET_UPDATE_API = ([uri]$api).AbsoluteUri
# A name of its own per run: 2 repos' tests on one PC must not share the updater's lock.
$tag8 = [guid]::NewGuid().ToString('N').Substring(0, 8)
$wname = "Test Widget $tag8"
$state = Join-Path $env:SOLARITY_WIDGET_UPDATE_HOME "test-widget-$tag8"
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Invoke-Updater([string[]]$ArgList) {
    $ErrorActionPreference = 'Continue'   # the updater's usage errors on stderr are expected here
    $out = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Script @ArgList 2>&1
    return @{ Code = $LASTEXITCODE; Out = ($out | Out-String) }
}
function Get-Cfg { Get-Content -LiteralPath (Join-Path $state 'config.json') -Raw | ConvertFrom-Json }

# A fake release: a zip with CHANGELOG.md and an installer that leaves a marker, its SHA256SUMS.txt and the API answer.
function New-Release([string]$Tag, [switch]$BadSum, [switch]$NoSums, [int]$InstallerExit = 0) {
    $v = $Tag.TrimStart('v')
    $src = Join-Path $root "src-$Tag"
    $null = New-Item -ItemType Directory -Force -Path $src
    Set-Content -LiteralPath (Join-Path $src 'CHANGELOG.md') -Value "# Changelog`r`n`r`n## Unreleased`r`n`r`n## $v (2026-12-01)`r`n"
    $marker = Join-Path $root "installed-$Tag.txt"
    Set-Content -LiteralPath (Join-Path $src 'Install Test.cmd') -Value "@echo off`r`necho installed>`"$marker`"`r`nexit /b $InstallerExit`r`n"
    $rel = Join-Path $root "rel-$Tag"
    $null = New-Item -ItemType Directory -Force -Path $rel
    $zip = Join-Path $rel 'test-widget.zip'
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip }
    [IO.Compression.ZipFile]::CreateFromDirectory($src, $zip)
    $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($BadSum) { $hash = ('0' * 64) }
    Set-Content -LiteralPath (Join-Path $rel 'SHA256SUMS.txt') -Value "$hash  test-widget.zip"
    $assets = @(@{ name = 'test-widget.zip'; browser_download_url = ([uri]$zip).AbsoluteUri })
    if (-not $NoSums) { $assets += @{ name = 'SHA256SUMS.txt'; browser_download_url = ([uri](Join-Path $rel 'SHA256SUMS.txt')).AbsoluteUri } }
    $dir = Join-Path $api 'Solarity-AI\test-widget\releases'
    $null = New-Item -ItemType Directory -Force -Path $dir
    Set-Content -LiteralPath (Join-Path $dir 'latest') -Value (@{ tag_name = $Tag; draft = $false; prerelease = $false; assets = $assets } | ConvertTo-Json -Depth 4)
    return $marker
}

try {
    $reg = @('-Widget', $wname, '-Repo', 'Solarity-AI/test-widget', '-Asset', 'test-widget.zip', '-Installer', 'Install Test.cmd')
    $first = Join-Path $root 'first'
    $null = New-Item -ItemType Directory -Path $first
    Set-Content -LiteralPath (Join-Path $first 'CHANGELOG.md') -Value "## Unreleased`r`n`r`n## 1.2.0 (2026-11-28)`r`n## 1.1.0`r`n"
    $r = Invoke-Updater (@('-Register') + $reg + @('-SourceDir', $first))
    Check ($r.Code -eq 0 -and (Get-Cfg).version -eq '1.2.0') 'register reads the newest numbered CHANGELOG version'
    Check (Test-Path -LiteralPath (Join-Path $state 'widget-release-update.ps1')) 'register copies the updater next to its settings'

    # The task -Register would add, built for real but written to a file instead of Task Scheduler.
    $taskFile = Join-Path $root 'task.json'
    $env:SOLARITY_WIDGET_UPDATE_TASK_FILE = $taskFile
    try { $before = Get-Date; $r = Invoke-Updater (@('-Register') + $reg + @('-SourceDir', $first)) }
    finally { Remove-Item env:SOLARITY_WIDGET_UPDATE_TASK_FILE -ErrorAction SilentlyContinue }
    $plan = $null; if (Test-Path -LiteralPath $taskFile) { $plan = Get-Content -LiteralPath $taskFile -Raw | ConvertFrom-Json }
    Check ($r.Code -eq 0 -and $plan -and $plan.interval -eq 'PT1H' -and -not $plan.duration) 'the release check task repeats every hour with no end'
    $startAt = if ($plan) { [datetime]::Parse($plan.start) } else { [datetime]::MinValue }
    Check ($startAt -ge $before.AddMinutes(59) -and $startAt -le $before.AddMinutes(62)) 'the first hourly check is 1 hour after the install'
    Check ($plan -and $plan.startWhenAvailable -and $plan.multipleInstances -eq 'IgnoreNew' -and $plan.timeLimit -eq 'PT30M') 'a missed check runs when the PC is back, never 2 at once, at most 30 min'
    Check ($plan -and "$($plan.execute) $($plan.arguments)" -match [regex]::Escape((Join-Path $state 'widget-release-update.ps1')) -and $plan.arguments -match "-Run -Widget `"$([regex]::Escape($wname))`"") 'the task runs the copied updater with -Run for this widget'
    Check ($r.Out -match 'hourly release check is on') 'register says the hourly release check is on'

    $null = New-Release 'v1.2.0'
    $r = Invoke-Updater @('-Run', '-Widget', $wname)
    Check ($r.Code -eq 0 -and (Get-Cfg).lastResult -like 'up to date*') 'the same release is up to date'

    $m = New-Release 'v1.10.0'
    $r = Invoke-Updater @('-Run', '-Widget', $wname)
    Check ($r.Code -eq 0 -and (Test-Path -LiteralPath $m)) 'a newer release (1.10.0 > 1.2.0) runs its installer'
    Check ((Get-Cfg).version -eq '1.10.0') 'the new version is recorded'
    Check (Test-Path -LiteralPath (Join-Path $state 'releases\v1.10.0\Install Test.cmd')) 'the unzipped release stays'

    $m = New-Release 'v1.9.0'
    $r = Invoke-Updater @('-Run', '-Widget', $wname)
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath $m) -and (Get-Cfg).version -eq '1.10.0') 'an older release is never installed'

    $m = New-Release 'v1.11.0' -BadSum
    $r = Invoke-Updater @('-Run', '-Widget', $wname)
    Check ($r.Code -eq 1 -and -not (Test-Path -LiteralPath $m) -and (Get-Cfg).version -eq '1.10.0') 'a wrong checksum installs nothing'

    $m = New-Release 'v1.11.0' -NoSums
    $r = Invoke-Updater @('-Run', '-Widget', $wname)
    Check ($r.Code -eq 1 -and -not (Test-Path -LiteralPath $m)) 'a release without SHA256SUMS.txt installs nothing'

    $m = New-Release 'v1.11.0' -InstallerExit 3
    $r = Invoke-Updater @('-Run', '-Widget', $wname)
    Check ($r.Code -eq 1 -and (Get-Cfg).version -eq '1.10.0' -and (Get-Cfg).lastResult -like 'failed*') 'a failed installer keeps the old version and says so'
    Check ((Get-Content -LiteralPath (Join-Path $state 'update.log') -Raw) -match 'FAIL') 'failures go to update.log'

    # A .cmd installer's exit code can be lost behind its last line; one that registers the new version has worked.
    $m = New-Release 'v1.12.0' -InstallerExit 5
    $cmd = Join-Path $root 'src-v1.12.0\Install Test.cmd'
    $regLine = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$Script`" -Register -Widget `"$wname`" -Repo Solarity-AI/test-widget -Asset test-widget.zip -Installer `"Install Test.cmd`" -SourceDir `"%~dp0.`""
    Set-Content -LiteralPath $cmd -Value ("@echo off`r`necho installed>`"$m`"`r`n$regLine`r`nexit /b 5`r`n")
    $rel = Join-Path $root 'rel-v1.12.0'
    Remove-Item -LiteralPath (Join-Path $rel 'test-widget.zip')
    [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $root 'src-v1.12.0'), (Join-Path $rel 'test-widget.zip'))
    Set-Content -LiteralPath (Join-Path $rel 'SHA256SUMS.txt') -Value ("{0}  test-widget.zip" -f (Get-FileHash -LiteralPath (Join-Path $rel 'test-widget.zip') -Algorithm SHA256).Hash.ToLowerInvariant())
    $r = Invoke-Updater @('-Run', '-Widget', $wname)
    Check ($r.Code -eq 0 -and (Get-Cfg).version -eq '1.12.0' -and (Get-Cfg).lastResult -eq 'installed v1.12.0') 'an installer that registered the new version counts as installed, whatever its exit code'

    # An installer that leaves a program running (a restarted widget) must not hold the check open.
    $m = New-Release 'v1.13.0'
    $cmd = Join-Path $root 'src-v1.13.0\Install Test.cmd'
    Set-Content -LiteralPath $cmd -Value ("@echo off`r`necho installed>`"$m`"`r`nstart `"`" /b ping -n 15 127.0.0.1`r`nexit /b 0`r`n")
    $rel = Join-Path $root 'rel-v1.13.0'
    Remove-Item -LiteralPath (Join-Path $rel 'test-widget.zip')
    [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $root 'src-v1.13.0'), (Join-Path $rel 'test-widget.zip'))
    Set-Content -LiteralPath (Join-Path $rel 'SHA256SUMS.txt') -Value ("{0}  test-widget.zip" -f (Get-FileHash -LiteralPath (Join-Path $rel 'test-widget.zip') -Algorithm SHA256).Hash.ToLowerInvariant())
    # Output to a file here too: a pipe from this test would be inherited by the program and hold the test, not the check.
    $t0 = Get-Date
    $runOut = Join-Path $root 'run-out.txt'
    & cmd.exe /d /c "powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Script`" -Run -Widget `"$wname`" < nul > `"$runOut`" 2>&1"
    $r = @{ Code = $LASTEXITCODE }
    $secs = ((Get-Date) - $t0).TotalSeconds
    Check ($r.Code -eq 0 -and (Get-Cfg).version -eq '1.13.0' -and $secs -lt 25) ("a program the installer leaves running does not hold the check ({0:N0} s, exit {1}, version {2})" -f $secs, $r.Code, (Get-Cfg).version)
    if ($r.Code -ne 0) { Get-Content -LiteralPath $runOut | Select-Object -Last 8 | ForEach-Object { Write-Host "    $_" } }

    $ps = Join-Path $root 'ps'
    $null = New-Item -ItemType Directory -Path $ps
    Set-Content -LiteralPath (Join-Path $ps 'w.ps1') -Value "`$script:Version       = '2.3.4'          # release version"
    # Real PowerShell 5.1 -TaskLog leaves a transcript open alongside install.ps1. Older version
    # discovery read every file here, failed on the transcript and never reached the widget source.
    $lock = [IO.File]::Open((Join-Path $ps 'install-last.log'), 'Create', 'Write', 'None')
    try {
        foreach ($install in 1, 2) {
            $r = Invoke-Updater (@('-Register') + $reg + @('-SourceDir', $ps))
            Check ($r.Code -eq 0 -and (Get-Cfg).version -eq '2.3.4') "register reads the script version with a locked install transcript (install $install)"
        }
    } finally { $lock.Dispose() }

    # A real lock on a source file must retry. Release it only after registration logs its first
    # failed attempt, so startup time and machine load cannot make the test miss the lock.
    $source = Join-Path $ps 'w.ps1'
    $log = Join-Path $state 'update.log'
    $lock = [IO.File]::Open($source, 'Open', 'Read', 'None')
    $job = $null
    try {
        $updater = (Resolve-Path -LiteralPath $Script).Path
        $args0 = @('-Register') + $reg + @('-SourceDir', $ps)
        $job = Start-Job {
            & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $using:updater @using:args0 | Out-Null
            $LASTEXITCODE
        }
        $until = [datetime]::UtcNow.AddSeconds(20)
        do {
            Start-Sleep -Milliseconds 100
            $retrySeen = Select-String -LiteralPath $log -Pattern 'retry 1/3 in 2 s' -Quiet
        } until ($retrySeen -or $job.State -ne 'Running' -or [datetime]::UtcNow -ge $until)
        $lock.Dispose()
        $null = Wait-Job -Job $job -Timeout 20
        Check ($retrySeen -and $job.State -eq 'Completed' -and (Receive-Job $job) -eq 0 -and (Get-Cfg).version -eq '2.3.4') 'a transient source lock retries, then registration succeeds'
    } finally {
        $lock.Dispose()
        if ($job) { Remove-Job $job -Force }
    }

    $lock = [IO.File]::Open($source, 'Open', 'Read', 'None')
    try {
        $timer = [Diagnostics.Stopwatch]::StartNew()
        $r = Invoke-Updater (@('-Register') + $reg + @('-SourceDir', $ps))
        $timer.Stop()
        Check ($r.Code -eq 1 -and ([regex]::Matches($r.Out, 'retry [1-3]/3 in 2 s')).Count -eq 3 -and $timer.Elapsed.TotalSeconds -ge 6) 'a persistent lock stops after 3 retries, each delayed by 2 seconds'
        Check ($r.Out -match 'FAIL +widget-release-update\.ps1:\d+ .*ReadAllText.*w\.ps1') 'registration failure names the throwing file, line, call and locked source in its final message'
    } finally { $lock.Dispose() }
    $cs = Join-Path $root 'cs\windows\src'
    $null = New-Item -ItemType Directory -Force -Path $cs
    Set-Content -LiteralPath (Join-Path $cs 'App.cs') -Value 'public const string Version = "3.4.5";'
    $r = Invoke-Updater (@('-Register') + $reg + @('-SourceDir', (Join-Path $root 'cs')))
    Check ((Get-Cfg).version -eq '3.4.5') 'register reads Version from the C# source'

    $r = Invoke-Updater @('-Run', '-Widget', 'Nobody Here')
    Check ($r.Code -eq 3) 'an unregistered widget exits 3'
    Set-Content -LiteralPath (Join-Path $state 'config.json') -Value '{truncated' -Encoding UTF8
    $r = Invoke-Updater @('-Run', '-Widget', $wname)
    Check ($r.Code -eq 3 -and (Get-Content -LiteralPath $log -Raw) -match 'config\.json could not be parsed') 'a corrupt config.json logs a warning and exits 3 on -Run'
    $r = Invoke-Updater (@('-Register') + $reg + @('-SourceDir', (Join-Path $root 'cs')))
    Check ($r.Code -eq 0 -and (Get-Cfg).version -eq '3.4.5') 're-registering repairs a corrupt config.json'
    $mName = "Local\SolarityWidgetReleaseUpdate-test-widget-$tag8"
    $abHolder = New-Object Threading.Mutex($false, $mName)
    try {
        $abProc = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -NoNewWindow -Wait -PassThru -ArgumentList @(
            '-NoProfile', '-NonInteractive', '-Command', "`$m = New-Object Threading.Mutex(`$false, '$mName'); [void]`$m.WaitOne()")
        $abProc.Dispose()
        $r = Invoke-Updater @('-Run', '-Widget', $wname)
        Check ($r.Code -eq 0 -and (Get-Cfg).lastResult -like 'up to date*') 'an abandoned mutex from a killed updater does not crash -Run'
    } finally { $abHolder.Dispose() }
    $r = Invoke-Updater @('-Widget', $wname)
    Check ($r.Code -eq 2) 'no mode is a usage error'
    $r = Invoke-Updater @('-Run', '-Widget', '..\evil')
    Check ($r.Code -eq 2) 'a widget name with a path is refused'

    # The program the v1.13.0 installer left running holds its output file; uninstallers stop the widget first.
    Get-CimInstance Win32_Process -Filter "Name='PING.EXE'" | Where-Object { $_.CommandLine -like '*127.0.0.1*' } |
        ForEach-Object { Wait-Process -Id $_.ProcessId -Timeout 30 -ErrorAction SilentlyContinue }
    $r = Invoke-Updater @('-Unregister', '-Widget', $wname)
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath $state)) 'unregister removes the settings folder'
}
finally {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item env:SOLARITY_WIDGET_UPDATE_HOME, env:SOLARITY_WIDGET_UPDATE_NO_TASK, env:SOLARITY_WIDGET_UPDATE_API -ErrorAction SilentlyContinue
}
if ($script:fail) { Write-Host "$($script:fail) failed" -ForegroundColor Red; exit 1 }
Write-Host 'All widget-release-update checks passed' -ForegroundColor Green
exit 0
