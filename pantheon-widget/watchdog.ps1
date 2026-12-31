# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
<#
.SYNOPSIS
    Watchdog for the Pantheon Usage Widget: brings the widget back when it died or hung (Windows PowerShell 5.1, no admin).

.DESCRIPTION
    install.ps1 registers the per-user scheduled task "Pantheon Usage Widget watchdog", which runs this script every
    5 minutes while you are signed in. It changes nothing unless the widget should be running:
      - the user chose Exit (the widget leaves an "exited-by-user" marker; the next start removes it),
      - Start with Windows is off (no Startup shortcut), or the widget is not installed  -> nothing happens.
    Otherwise it starts the widget when no widget process is running, and replaces a widget whose UI heartbeat
    (the "heartbeat" file, rewritten every 20 s by the UI thread) is stale and that is either not responding or was
    already stale on the previous check. Right after sleep the heartbeat is always old, so one stale check alone never
    replaces a healthy widget. Actions are logged to watchdog.log in the widget folder.

    A pill that stays hidden for over 60 s with no full-screen window in front is a fault too: the watchdog shows its
    window again, and replaces the widget when that does not help. Each fault it finds, and scores older than an hour,
    is also 1 JSON line in alarms.jsonl in the widget folder ({"at","kind","detail","action"}), for a monitoring tool.
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'

$script:AppName      = 'PantheonWidget'
$script:WidgetFile   = 'pantheon-widget.ps1'
$script:ProductName  = 'Pantheon'
$script:HiddenSeconds = 60   # hidden this long with no full-screen window in front = a fault
$script:ScoresStaleSeconds = 3600   # the scores are read on every poll
$script:StaleSeconds = 180   # heartbeat older than this counts as stale (the UI writes it every 20 s)

function Get-WatchdogCollectorStaleSeconds {
    param([string]$AppDir)
    $poll = 120
    try {
        $sp = Join-Path $AppDir 'settings.json'
        if (Test-Path -LiteralPath $sp -PathType Leaf) {
            $cfg = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($sp))
            if ($null -ne $cfg -and $cfg.PSObject.Properties['poll'] -and $cfg.poll -in 60, 120, 300, 600) { $poll = [int]$cfg.poll }
        }
    } catch { }
    return [double][Math]::Max(360, $poll * 3)
}

function Get-WatchdogAction {
    # Pure decision: 'none', 'start' or 'replace', plus whether this check saw a stale UI or collector heartbeat.
    param(
        [bool]$Installed,          # widget script present
        [bool]$StartupOn,          # Startup shortcut present (Start with Windows)
        [bool]$ExitedByUser,       # the user chose Exit
        [bool]$Running,            # a widget process exists
        [double]$HeartbeatAge,     # seconds since the UI last wrote its heartbeat (-1 = no heartbeat file)
        [bool]$Responding,         # Windows says the widget's window answers messages
        [bool]$WasStale,           # the previous check also saw a stale heartbeat
        [double]$StaleSeconds = 180,
        [double]$CollectorHeartbeatAge = -1,   # seconds since the collector last finished (-1 = not written yet)
        [double]$CollectorStaleSeconds = 360
    )
    if (-not $Installed -or -not $StartupOn -or $ExitedByUser) { return @{ action = 'none'; stale = $false } }
    if (-not $Running) { return @{ action = 'start'; stale = $false } }
    $uiStale = ($HeartbeatAge -ge $StaleSeconds)
    $collectorStale = ($CollectorHeartbeatAge -ge 0 -and $CollectorHeartbeatAge -ge $CollectorStaleSeconds)
    $stale = ($uiStale -or $collectorStale)
    if ($stale -and (-not $Responding -or $WasStale)) { return @{ action = 'replace'; stale = $true } }
    return @{ action = 'none'; stale = $stale }
}

function Write-WatchdogLog {
    param([string]$Line)
    try {
        $log = Join-Path $script:AppDir 'watchdog.log'
        if ((Test-Path -LiteralPath $log) -and (Get-Item -LiteralPath $log).Length -gt 65536) { Move-Item -LiteralPath $log -Destination "$log.1" -Force }
        [IO.File]::AppendAllText($log, ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Line) + [Environment]::NewLine, (New-Object Text.UTF8Encoding($false)))
    } catch { }
}

function Write-WatchdogAlarm {
    param([string]$Kind, [string]$Detail, [string]$Action)
    Write-WatchdogLog "ALARM ${Kind}: $Detail; $Action"
    try {
        $file = Join-Path $script:AppDir 'alarms.jsonl'
        if ((Test-Path -LiteralPath $file) -and (Get-Item -LiteralPath $file).Length -gt 65536) { Move-Item -LiteralPath $file -Destination "$file.1" -Force }
        $line = ConvertTo-Json ([ordered]@{ at = [DateTime]::UtcNow.ToString('s') + 'Z'; kind = $Kind; detail = $Detail; action = $Action }) -Compress
        [IO.File]::AppendAllText($file, $line + "`n", (New-Object Text.UTF8Encoding($false)))
    } catch { }
}

function Initialize-WatchdogNative {
    if ('UsageWidgetWatchdog.Native' -as [type]) { return }
    Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
namespace UsageWidgetWatchdog {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }
    public static class Native {
        [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
        [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr h, int cmd);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
        [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr h, uint flags);
        [DllImport("user32.dll")] static extern bool GetMonitorInfo(IntPtr m, ref MONITORINFO mi);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder sb, int max);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
        static Native() { SetProcessDPIAware(); }
        public static int Owner(long h) { uint pid; GetWindowThreadProcessId(new IntPtr(h), out pid); return (int)pid; }
        public static bool Visible(long h) { return IsWindowVisible(new IntPtr(h)); }
        public static void Show(long h) { ShowWindowAsync(new IntPtr(h), 8); }   // SW_SHOWNA, without waiting for a stuck window
        // The lists are the widget's own (UsageWidget.Native); a test keeps the 2 copies equal.
        static readonly string[] ShellClasses = { "Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "MultitaskingViewFrame",
            "XamlExplorerHostIslandWindow", "TaskListThumbnailWnd", "ForegroundStaging",
            "Windows.UI.Input.InputSite.WindowClass", "NotifyIconOverflowWindow", "TopLevelWindowForOverflowXamlIsland" };
        static readonly string[] ShellProcesses = { "explorer", "StartMenuExperienceHost", "SearchHost", "SearchApp", "ShellExperienceHost", "ShellHost",
            "TextInputHost", "SnippingTool", "ScreenClippingHost", "ScreenSketch" };
        // A full-screen window on the pill's monitor, by the same rule as the widget's.
        public static bool FullscreenInFront(long pill) {
            IntPtr h = GetForegroundWindow();
            if (h == IntPtr.Zero) return false;
            StringBuilder sb = new StringBuilder(128); GetClassName(h, sb, 128);
            if (Array.IndexOf(ShellClasses, sb.ToString()) >= 0) return false;
            RECT w; if (!GetWindowRect(h, out w)) return false;
            MONITORINFO mi = new MONITORINFO(); mi.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
            if (!GetMonitorInfo(MonitorFromWindow(new IntPtr(pill), 2), ref mi)) return false;
            RECT m = mi.rcMonitor;
            if (w.Left > m.Left || w.Top > m.Top || w.Right < m.Right || w.Bottom < m.Bottom) return false;
            uint pid; GetWindowThreadProcessId(h, out pid);
            string name = ""; try { using (Process p = Process.GetProcessById((int)pid)) name = p.ProcessName; } catch { }
            foreach (string s in ShellProcesses) if (string.Equals(s, name, StringComparison.OrdinalIgnoreCase)) return false;
            return true;
        }
    }
}
'@
}

function Get-PillView {
    # The pill's window as Windows sees it now: { visible, fullscreen }, or $null when it is not one of ours.
    param([long]$Hwnd, [int[]]$WidgetPids)
    Initialize-WatchdogNative
    if ([UsageWidgetWatchdog.Native]::Owner($Hwnd) -notin $WidgetPids) { return $null }
    return @{ visible = [UsageWidgetWatchdog.Native]::Visible($Hwnd); fullscreen = [UsageWidgetWatchdog.Native]::FullscreenInFront($Hwnd) }
}

function Show-PillWindow { param([long]$Hwnd) [UsageWidgetWatchdog.Native]::Show($Hwnd) }

function Repair-HiddenPill {
    # 'none' (it shows, or a full-screen window is rightly in front), 'shown' (brought back) or 'replace' (it stays hidden).
    param([string]$StatePath, [int[]]$WidgetPids, [double]$HiddenSeconds = 60, [int]$StepMs = 5000)
    if (-not (Test-Path -LiteralPath $StatePath -PathType Leaf)) { return 'none' }
    try { $state = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($StatePath)); $hwnd = [long]$state.hwnd } catch { return 'none' }
    # The widget rewrites the file every 20 s: a fresh "visible" needs no look at the windows.
    $fresh = ([DateTime]::UtcNow - (Get-Item -LiteralPath $StatePath).LastWriteTimeUtc).TotalSeconds -lt 60
    if ($fresh -and $state.visible) { return 'none' }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        $view = Get-PillView $hwnd $WidgetPids
        if ($null -eq $view -or $view.visible -or $view.fullscreen) { return 'none' }
        if ($watch.Elapsed.TotalSeconds -gt $HiddenSeconds) { break }
        Start-Sleep -Milliseconds $StepMs
    }
    Show-PillWindow $hwnd
    Start-Sleep -Milliseconds ([Math]::Min($StepMs, 3000))
    $view = Get-PillView $hwnd $WidgetPids
    if ($null -ne $view -and $view.visible) { return 'shown' }
    return 'replace'
}

function Test-ScoresStale {
    # 1 alarm when the scores stop arriving, not 1 every 5 minutes: the marker file stays until they are fresh again.
    param([string]$ScoresPath, [string]$MarkerPath, [double]$StaleSeconds = 3600)
    if (-not (Test-Path -LiteralPath $ScoresPath -PathType Leaf)) { return $false }   # scores are optional
    $age = ([DateTime]::UtcNow - (Get-Item -LiteralPath $ScoresPath).LastWriteTimeUtc).TotalSeconds
    if ($age -lt $StaleSeconds) { Remove-Item -LiteralPath $MarkerPath -Force -ErrorAction SilentlyContinue; return $false }
    if (Test-Path -LiteralPath $MarkerPath) { return $false }
    try { [IO.File]::WriteAllText($MarkerPath, 'stale') } catch { }
    return $true
}

function Invoke-Watchdog {
    $script:AppDir = Join-Path $env:LOCALAPPDATA $script:AppName
    $widget    = Join-Path $script:AppDir $script:WidgetFile
    $shortcut  = Join-Path ([Environment]::GetFolderPath('Startup')) ('{0} Usage Widget.lnk' -f $script:ProductName)
    $marker    = Join-Path $script:AppDir 'exited-by-user'
    $heartbeat = Join-Path $script:AppDir 'heartbeat'
    $collectorHeartbeat = Join-Path $script:AppDir 'collector-heartbeat'
    $statePath = Join-Path $script:AppDir 'watchdog-state'
    $pattern   = '(?i)[\\/"\s]' + [regex]::Escape($script:WidgetFile)

    $procs = @()
    $installed = Test-Path -LiteralPath $widget -PathType Leaf
    if ($installed) {
        # A failed query must not read as "not running", or a second widget would start (#38).
        try {
            $procs = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -OperationTimeoutSec 30 -ErrorAction Stop |
                Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine -match $pattern })
        } catch {
            Write-WatchdogLog "could not list processes ($($_.Exception.Message)); skipped this check"
            return
        }
    }
    $age = -1.0
    if (Test-Path -LiteralPath $heartbeat) { $age = ([DateTime]::UtcNow - (Get-Item -LiteralPath $heartbeat).LastWriteTimeUtc).TotalSeconds }
    $collectorAge = -1.0
    if (Test-Path -LiteralPath $collectorHeartbeat) { $collectorAge = ([DateTime]::UtcNow - (Get-Item -LiteralPath $collectorHeartbeat).LastWriteTimeUtc).TotalSeconds }
    $collectorStale = Get-WatchdogCollectorStaleSeconds $script:AppDir
    $responding = $true
    foreach ($p in $procs) { try { if (-not (Get-Process -Id $p.ProcessId -ErrorAction Stop).Responding) { $responding = $false } } catch { } }
    $wasStale = Test-Path -LiteralPath $statePath

    $d = Get-WatchdogAction -Installed $installed -StartupOn (Test-Path -LiteralPath $shortcut) -ExitedByUser (Test-Path -LiteralPath $marker) `
        -Running ($procs.Count -gt 0) -HeartbeatAge $(if ($age -lt 0) { [double]::MaxValue } else { $age }) -Responding $responding -WasStale $wasStale -StaleSeconds $script:StaleSeconds `
        -CollectorHeartbeatAge $collectorAge -CollectorStaleSeconds $collectorStale
    if ($d.stale) { try { [IO.File]::WriteAllText($statePath, 'stale') } catch { } }
    elseif ($wasStale) { Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue }
    $replaceWhy = 'hung'
    if ($d.action -eq 'none' -and $procs.Count -gt 0) {
        if (Test-ScoresStale (Join-Path $script:AppDir 'day-scores.json') (Join-Path $script:AppDir 'scores-stale') $script:ScoresStaleSeconds) {
            Write-WatchdogAlarm 'scores-stale' 'no new scores for over an hour' 'see widget.log'
        }
        $hidden = 'none'
        try { $hidden = Repair-HiddenPill (Join-Path $script:AppDir 'pill-state') @($procs | ForEach-Object { [int]$_.ProcessId }) $script:HiddenSeconds }
        catch { Write-WatchdogLog "could not check the pill's window: $($_.Exception.Message)" }
        if ($hidden -eq 'shown') { Write-WatchdogAlarm 'pill-hidden' "hidden for over $($script:HiddenSeconds) s with no full-screen window in front" 'shown again' }
        if ($hidden -eq 'replace') { $d.action = 'replace'; $replaceWhy = 'hidden' }
    }
    if ($d.action -eq 'none') { return }

    if ($d.action -eq 'replace') {
        # End each widget with its whole tree (the collector and the CLI it runs), so nothing is left behind (#35).
        foreach ($p in $procs) {
            try { & cmd.exe /d /c ('"{0}" /T /F /PID {1} >nul 2>nul' -f [IO.Path]::Combine($env:SystemRoot, 'System32', 'taskkill.exe'), $p.ProcessId) } catch { }
            try { Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop } catch { }
        }
        Write-WatchdogAlarm $(if ($replaceWhy -eq 'hidden') { 'pill-hidden' } else { 'widget-hung' }) ('widget {4} (pid {0}; ui heartbeat {1:N0} s old, collector heartbeat {2:N0} s old, responding={3})' -f (($procs | ForEach-Object { $_.ProcessId }) -join ','), $age, $collectorAge, $responding, $replaceWhy) 'replaced'
        Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $collectorHeartbeat -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 800
    } else {
        Write-WatchdogAlarm 'widget-gone' 'the widget was not running' 'started it'
    }
    Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -WindowStyle Hidden -WorkingDirectory $env:USERPROFILE -ArgumentList @(
        '-NoProfile', '-STA', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $widget))
}

if ($MyInvocation.InvocationName -ne '.') { try { Invoke-Watchdog } catch { Write-WatchdogLog "watchdog error: $($_.Exception.Message)" } }
