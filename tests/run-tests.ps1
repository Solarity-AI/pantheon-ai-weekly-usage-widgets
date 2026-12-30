# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
<#
.SYNOPSIS
    Runs every check: generated parts up to date, packaging, the release updater, then the widget core and
    Pantheon test suites.
.DESCRIPTION
    Simulated tests only: fixture readings and fake collectors, no network, nothing installed.
    Run it in Windows PowerShell 5.1 (it needs WPF):
        powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-tests.ps1 [-Suite All|Core|Pantheon] [-Filter <text>] [-Parts <list>]
    -Suite runs one widget's suite (the shared checks always run). -Filter runs only checks whose name matches
    <text> (case-insensitive substring or wildcard) and skips the slow shared and unrelated subprocess checks.
    -Parts runs only the parts named, separated by commas: CI passes those that tools\pick-tests.mjs picked for a change.
    An installed, running widget can stay open (own app name, mutex and LOCALAPPDATA).
#>
param(
    [ValidateSet('All', 'Core', 'Pantheon')][string]$Suite = 'All',
    [string]$Filter = '',
    [string]$Parts = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$work = Join-Path ([IO.Path]::GetTempPath()) ('usage-widget-tests-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$ps = Join-Path $PSHOME 'powershell.exe'
$fail = 0
# The parts: quick = the shared checks without the 2 updater tests, updater and posix = those 2, updates = only Core's
# release update checks. Without -Parts everything runs, as far as -Suite and -Filter let it.
$allParts = 'quick', 'updater', 'posix', 'updates', 'core', 'pantheon'
$picked = @('quick', 'updater', 'posix') + $(if ($Suite -eq 'All') { 'core', 'pantheon' } else { $Suite })
if ($PSBoundParameters.ContainsKey('Parts')) {
    $picked = @($Parts -split ',')
    if (@($picked | Where-Object { $_ -notin $allParts }).Count -gt 0 -or $Suite -ne 'All' -or $Filter) {
        Write-Host "FAIL -Parts '$Parts': name 1 or more of $($allParts -join ', '), without -Suite and -Filter"; exit 1
    }
}
function Invoke-Child {
    # Runs a child process with its stderr merged into the output. Under 'Stop', Windows PowerShell 5.1 turns the first
    # stderr line of a 2>&1 native call into a terminating error, which aborted the whole run with no suite result (#568).
    param([string]$Exe, [object[]]$ArgList)
    $ErrorActionPreference = 'Continue'
    & $Exe @ArgList 2>&1
}

if ([string]::IsNullOrWhiteSpace($Filter)) {
if ($picked -contains 'quick') {
& $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\sync.ps1') -Check
if ($LASTEXITCODE -ne 0) { $fail++ }
# sync.ps1 must refuse non-UTF-8 .ps1 files without rewriting them to U+FFFD and must ignore scripts under dist/.
$syncWork = Join-Path $work 'sync-utf8'
foreach ($sub in 'tools', 'shared', 'pantheon-widget', 'dist') { [void](New-Item -ItemType Directory -Path (Join-Path $syncWork $sub) -Force) }
foreach ($pair in @(@('tools\sync.ps1', 'tools\sync.ps1'), @('shared\WidgetStrip.cs', 'shared\WidgetStrip.cs'), @('shared\widget-release-update.ps1', 'shared\widget-release-update.ps1'), @('pantheon-widget\pantheon-widget.ps1', 'pantheon-widget\pantheon-widget.ps1'), @('pantheon-widget\widget-release-update.ps1', 'pantheon-widget\widget-release-update.ps1'))) {
    Copy-Item -LiteralPath (Join-Path $root $pair[0]) -Destination (Join-Path $syncWork $pair[1]) -Force
}
$badPs1 = Join-Path $syncWork 'bad-cp1252.ps1'
$badBytes = [byte[]]@(0x23, 0x20, 0x97, 0x0A)
[IO.File]::WriteAllBytes($badPs1, $badBytes)
$distPs1 = Join-Path $syncWork 'dist\extracted.ps1'
[IO.File]::WriteAllBytes($distPs1, [byte[]]@(0x23, 0x20, 0x6F, 0x6B, 0x0A))
$syncOut = Invoke-Child $ps @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $syncWork 'tools\sync.ps1')) | Out-String
$syncRc = $LASTEXITCODE
$afterBytes = [IO.File]::ReadAllBytes($badPs1)
$distAfter = [IO.File]::ReadAllBytes($distPs1)
Remove-Item -LiteralPath $badPs1 -Force
[IO.File]::WriteAllText((Join-Path $syncWork '.editorconfig'), "[*.ps1]`ncharset = utf-8`n", (New-Object Text.UTF8Encoding($false)))
$noBomPs1 = Join-Path $syncWork 'no-bom.ps1'
[IO.File]::WriteAllText($noBomPs1, "# ok`n", (New-Object Text.UTF8Encoding($false)))
$ecOut = Invoke-Child $ps @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $syncWork 'tools\sync.ps1'), '-Check') | Out-String
$ecRc = $LASTEXITCODE
$syncOk = ($syncRc -ne 0) -and ($syncOut -match 'bad-cp1252\.ps1: not valid UTF-8') -and
    ([Convert]::ToBase64String($afterBytes) -eq [Convert]::ToBase64String($badBytes)) -and
    ($distAfter.Length -eq 5) -and
    ($ecRc -ne 0) -and ($ecOut -match 'no-bom\.ps1: no UTF-8 BOM') -and ($ecOut -match '\.editorconfig: missing charset = utf-8-bom')
if (-not $syncOk) { Write-Host "FAIL tools\sync.ps1 UTF-8/BOM/.editorconfig guard (rc=$syncRc ecRc=$ecRc distLen=$($distAfter.Length))"; $fail++ }
else { Write-Host 'Sync guard OK (rejects invalid UTF-8, missing BOM, bad .editorconfig; ignores dist/)' }

# Website and README: every local link and image exists (the Website workflow checks it again before deploying).
$broken = @()
foreach ($page in @(@{ file = 'site\index.html'; base = 'site' }, @{ file = 'README.md'; base = '.' })) {
    $text = [IO.File]::ReadAllText((Join-Path $root $page.file))
    $refs = @([regex]::Matches($text, '(?:src|href)="([^"#:?]+)(?:[#?][^"]*)?"|\]\(([^)#:?\s]+)(?:[#?][^)\s]*)?\)') | ForEach-Object { if ($_.Groups[1].Success) { $_.Groups[1].Value } else { $_.Groups[2].Value } } | Where-Object { $_ -and $_ -ne './' } | Sort-Object -Unique)
    foreach ($r in $refs) { if (-not (Test-Path -LiteralPath (Join-Path (Join-Path $root $page.base) ([Uri]::UnescapeDataString($r))))) { $broken += "$($page.file) -> $r" } }
}
if ($broken.Count -gt 0) { $broken | ForEach-Object { Write-Host "FAIL missing link target: $_" }; $fail++ } else { Write-Host 'Links OK (website and README)' }
$docImgFiles = @(Get-ChildItem -LiteralPath (Join-Path $root 'docs\images') -File -ErrorAction SilentlyContinue)
$docImgBytes = ($docImgFiles | Measure-Object -Property Length -Sum).Sum
$docImgOld = @($docImgFiles | Where-Object { $_.Name -match '^pantheon-\d+-\d+-|-(?:360|2560)\.png$' })
if ($docImgOld.Count -gt 0 -or $docImgBytes -gt 5MB) { Write-Host ("FAIL docs/images has unused versioned or oversized screenshots ({0} files, {1:N1} MB)" -f $docImgFiles.Count, ($docImgBytes / 1MB)); $fail++ } else { Write-Host ("Docs images OK ({0} files, {1:N2} MB)" -f $docImgFiles.Count, ($docImgBytes / 1MB)) }
$readmeText = [IO.File]::ReadAllText((Join-Path $root 'README.md'))
if ($readmeText -notmatch 'usage service account') { Write-Host 'FAIL README.md must clearly state that live readings require a usage service account (#640)'; $fail++ } else { Write-Host 'README requirements OK (usage service account stated)' }
$siteHtml = [IO.File]::ReadAllText((Join-Path $root 'site\index.html'))
$llmsTxt = [IO.File]::ReadAllText((Join-Path $root 'site\llms.txt'))
if ($siteHtml -notmatch 'Claude, Codex, Antigravity and Grok' -or $siteHtml -notmatch 'xAI' -or $llmsTxt -notmatch 'Claude, Codex, Antigravity and Grok') { Write-Host 'FAIL site/index.html and site/llms.txt must list Grok and xAI alongside Claude, Codex and Antigravity (#638)'; $fail++ } else { Write-Host 'Site providers OK (Claude, Codex, Antigravity and Grok listed)' }
if ($siteHtml -notmatch 'scroll-margin-top' -or $siteHtml -notmatch 'hashchange' -or $siteHtml -match 'background:var\(--red\)[^<]*<b>Too fast:</b>') {
    Write-Host 'FAIL website: sticky-header anchor offset, #privacy details open handler, or non-red Too fast dot missing in site/index.html'; $fail++
} else { Write-Host 'Website polish OK (anchor offset, #privacy auto-open, non-red pace legend)' }
# Website workflow: deploy-pages runs in a later job than upload-pages-artifact. In 1 job its artifact lookup can run
# before the upload is listed and the deploy fails with "No artifacts named github-pages" (#398).
$pagesJobs = [regex]::Split(([IO.File]::ReadAllText((Join-Path $root '.github\workflows\pages.yml')) -split '(?m)^jobs:\s*$', 2)[1], '(?m)^  (?=[A-Za-z_-]+:\s*$)')
$uploadJob = @($pagesJobs | Where-Object { $_ -match 'actions/upload-pages-artifact@' })
$deployJob = @($pagesJobs | Where-Object { $_ -match 'actions/deploy-pages@' })
if ($uploadJob.Count -ne 1 -or $deployJob.Count -ne 1 -or $uploadJob[0] -eq $deployJob[0] -or $deployJob[0] -notmatch '(?m)^\s+needs:\s*\[?\s*build\b') { Write-Host 'FAIL Website workflow: deploy-pages must run in its own job that needs the build job (#398)'; $fail++ } else { Write-Host 'Website workflow OK (deploy in its own job after the build)' }
$ciYml = [IO.File]::ReadAllText((Join-Path $root '.github\workflows\ci.yml'))
if ($ciYml -notmatch 'AIW_PRIVATE_WORDS:\s*\$\{\{\s*secrets\.AIW_PRIVATE_WORDS\s*\}\}') { Write-Host 'FAIL CI workflow: verify.ps1 step must pass secrets.AIW_PRIVATE_WORDS so privacy-check.sh scans private names'; $fail++ } else { Write-Host 'CI privacy workflow OK (AIW_PRIVATE_WORDS forwarded)' }
$retiredAuto = @('macos.yml', 'linux.yml' | Where-Object {
    $wfPath = Join-Path $root ".github\workflows\$_"
    (Test-Path -LiteralPath $wfPath) -and ([IO.File]::ReadAllText($wfPath) -match '(?m)^\s+(pull_request|push):')
})
if ($retiredAuto.Count -gt 0) { Write-Host "FAIL retired port workflows must not run automatically on push or pull_request (#661): $($retiredAuto -join ', ')"; $fail++ } else { Write-Host 'Retired port workflows OK (manual workflow_dispatch only)' }
if ($ciYml -notmatch 'actions/cache@' -or $ciYml -notmatch 'PSScriptAnalyzer') { Write-Host 'FAIL CI workflow: must cache PSScriptAnalyzer across runs (#675)'; $fail++ } else { Write-Host 'CI lint cache OK (PSScriptAnalyzer cached)' }
if ($ciYml -notmatch 'card-sizes\.txt' -or $ciYml -notmatch 'CLIPPED') { Write-Host 'FAIL CI workflow: --render step must fail when card-sizes.txt reports CLIPPED (#654)'; $fail++ } else { Write-Host 'CI render clip gate OK (fails on CLIPPED)' }
$floatingWin = @('ci.yml', 'release.yml', 'render.yml' | Where-Object { [IO.File]::ReadAllText((Join-Path $root ".github\workflows\$_")) -match 'runs-on:\s*windows-latest\b' })
if ($floatingWin.Count -gt 0) { Write-Host "FAIL workflows must pin a named Windows image instead of windows-latest (#683): $($floatingWin -join ', ')"; $fail++ } else { Write-Host 'Windows runner images OK (named image pinned)' }
$pssaCfg = [IO.File]::ReadAllText((Join-Path $root 'PSScriptAnalyzerSettings.psd1'))
if ($pssaCfg -match 'PSAvoidUsingPlainTextForPassword') { Write-Host 'FAIL PSScriptAnalyzerSettings.psd1 must not globally exclude PSAvoidUsingPlainTextForPassword (#668)'; $fail++ } else { Write-Host 'Lint security rule OK (PSAvoidUsingPlainTextForPassword active)' }
# Times on the card and in alerts are 24-hour with English day names. Culture-dependent time formats mix
# "2:00 PM" or "Sa" into that text (QA-02), so no Windows script may use them.
$cultureTimes = @(Get-ChildItem -Path $root -Recurse -Filter *.ps1 | Where-Object { $_.FullName -notmatch '\\(tests|dist)\\' } |
    Select-String -Pattern 'ToShortTimeString|ToLongTimeString|ToShortDateString|ToLongDateString' | ForEach-Object { "$($_.Filename):$($_.LineNumber)" })
if ($cultureTimes.Count -gt 0) { Write-Host "FAIL culture-dependent time format (use 'HH:mm' with InvariantCulture): $($cultureTimes -join ', ')"; $fail++ } else { Write-Host 'Time formats OK (24-hour, invariant)' }
# Version check and packaging (the same step the release workflow runs).
& $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tools\package.ps1') | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Host 'FAIL packaging or version check (tools\package.ps1)'; $fail++ } else { Write-Host 'Package OK (version, changelog and zips)' }
# Every file the Release workflow uploads must be one tools\package.ps1 builds: v1.17.0 failed to publish when
# release.yml still uploaded the retired widgets' zips (#515).
$uploads = @([regex]::Matches([IO.File]::ReadAllText((Join-Path $root '.github\workflows\release.yml')), '(?m)gh release create .*$') |
    ForEach-Object { [regex]::Matches($_.Value, 'dist\\([\w.-]+)') } | ForEach-Object { $_.Groups[1].Value })
$notBuilt = @($uploads | Where-Object { -not (Test-Path -LiteralPath (Join-Path $root "dist\$_")) })
if ($uploads.Count -eq 0 -or $notBuilt.Count -gt 0) { Write-Host "FAIL release.yml uploads files tools\package.ps1 does not build: $($notBuilt -join ', ')"; $fail++ } else { Write-Host "Release uploads OK ($($uploads.Count) files, all built)" }
# A version bump merge and its tag push start 2 Release runs: they must share 1 concurrency group (no ref in it) and
# the publish step must accept a release the other run created, or the slower run fails (v1.18.0, #514).
$releaseYml = [IO.File]::ReadAllText((Join-Path $root '.github\workflows\release.yml'))
$group = [regex]::Match($releaseYml, '(?m)^concurrency:\s*\r?\n\s+group:\s*(.+?)\s*$').Groups[1].Value
if (-not $group -or $group -match 'github\.(ref|ref_name|sha|run_id)') { Write-Host "FAIL release.yml concurrency group '$group' is per ref: a main run and its tag run race (#514)"; $fail++ }
elseif ($releaseYml -notmatch '(?s)gh release create .*?gh release view \$tag') { Write-Host 'FAIL release.yml publish step fails when the other run already published the tag (#514)'; $fail++ }
else { Write-Host "Release runs OK (1 shared group '$group', existing release accepted)" }
# Every release is titled with its tag and the Dallas date, never the tag alone.
if ($releaseYml -notmatch '\$title = "\$tag \$\(\[char\]0xB7\) \$day"[\s\S]*--title \$title ') { Write-Host 'FAIL release.yml does not title the release with the tag and the date'; $fail++ } else { Write-Host 'Release title OK (tag and date)' }
# The README inside the zip has no docs\ or macos\ folder beside it: every link must be absolute (QA-09).
Add-Type -AssemblyName System.IO.Compression.FileSystem
$z = [IO.Compression.ZipFile]::OpenRead((Join-Path $root 'dist\ai-usage-taskbar-widgets.zip'))
try {
    $rd = New-Object IO.StreamReader($z.GetEntry('README.md').Open()); $zr = $rd.ReadToEnd(); $rd.Dispose()
    foreach ($entry in @('Install Pantheon widget.cmd', 'pantheon-widget/install.ps1', 'pantheon-widget/pantheon-widget.ps1',
            'pantheon-widget/pantheon-usage.ps1', 'pantheon-widget/pantheon-credentials.ps1', 'pantheon-widget/pantheon-alerts.ps1',
            'pantheon-widget/pantheon-view.ps1', 'pantheon-widget/watchdog.ps1', 'pantheon-widget/uninstall.ps1')) {
        if (-not $z.GetEntry($entry)) { Write-Host "FAIL missing Pantheon release entry: $entry"; $fail++ }
    }
} finally { $z.Dispose() }
$rel = @([regex]::Matches($zr, '(?:src|href)="([^"]+)"|\]\(([^)\s]+)\)') | ForEach-Object { if ($_.Groups[1].Success) { $_.Groups[1].Value } else { $_.Groups[2].Value } } | Where-Object { $_ -notmatch '^(?:https?:|mailto:|#)' })
if ($rel.Count -gt 0) { Write-Host "FAIL zip README has relative links: $($rel -join ', ')"; $fail++ } else { Write-Host 'Zip README links OK (all absolute)' }
# Every widget zip ships the release updater next to its installer (install.ps1 runs its -Register).
$noUpdater = @(Get-ChildItem -LiteralPath (Join-Path $root 'dist') -Filter '*.zip' | ForEach-Object {
    $z = [IO.Compression.ZipFile]::OpenRead($_.FullName)
    try { $names = @($z.Entries | ForEach-Object { $_.FullName }) } finally { $z.Dispose() }
    foreach ($inst in @($names | Where-Object { $_ -like '*/install.ps1' })) { if ($names -notcontains ($inst -replace 'install\.ps1$', 'widget-release-update.ps1')) { "$($_.Name): $inst" } } })
if ($noUpdater.Count -gt 0) { Write-Host "FAIL zip without widget-release-update.ps1 next to: $($noUpdater -join ', ')"; $fail++ } else { Write-Host 'Zips ship the release updater next to each installer' }
}
# The release updater (shared\widget-release-update.ps1, the same in every Solarity widget repo): a fake release on disk,
# no network, no Task Scheduler change.
if ($picked -contains 'updater') {
$out = Invoke-Child $ps @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'widget-release-update-test.ps1'), '-Script', (Join-Path $root 'shared\widget-release-update.ps1')) | Out-String -Width 250
if ($LASTEXITCODE -ne 0) { ($out -split "`r?`n") | Where-Object { $_ -match '^FAIL\s' } | ForEach-Object { Write-Host $_.TrimEnd() }; Write-Host 'FAIL release updater test (tests\widget-release-update-test.ps1)'; $fail++ }
else { Write-Host ('Release updater OK ({0} checks)' -f ([regex]::Matches($out, '(?m)^PASS ')).Count) }
}
# Privacy check script: broken regex fails loudly, 1-file match never leaks the secret, and common Windows user-folder paths are caught.
$shCmd = Get-Command sh -ErrorAction SilentlyContinue
if (-not $shCmd) { foreach ($c in @("$env:ProgramFiles\Git\bin\sh.exe", "${env:ProgramFiles(x86)}\Git\bin\sh.exe")) { if (Test-Path -LiteralPath $c) { $shCmd = $c; break } } }
if ($shCmd) {
    $shExe = if ($shCmd -is [string]) { $shCmd } else { $shCmd.Source }
    if ($picked -contains 'quick') {
    $pWork = Join-Path $work 'privacy-test'
    [void](New-Item -ItemType Directory -Path (Join-Path $pWork 'tools') -Force)
    Copy-Item -LiteralPath (Join-Path $root 'tools\privacy-check.sh') -Destination (Join-Path $pWork 'tools\privacy-check.sh') -Force
    $pScript = Join-Path $pWork 'tools\privacy-check.sh'
    $savedWords = $env:AIW_PRIVATE_WORDS
    try {
        [void](Invoke-Child 'git' @('-C', $pWork, 'init', '-q'))
        $secretToken = 'PrivateFixtureName99'
        [IO.File]::WriteAllText((Join-Path $pWork 'note.txt'), "hello $secretToken`n")
        [void](Invoke-Child 'git' @('-C', $pWork, 'add', 'note.txt'))
        $env:AIW_PRIVATE_WORDS = '(bad'
        [void](Invoke-Child $shExe @($pScript)); $badRc = $LASTEXITCODE
        $env:AIW_PRIVATE_WORDS = $secretToken
        $oneOut = Invoke-Child $shExe @($pScript) | Out-String; $oneRc = $LASTEXITCODE
        $env:AIW_PRIVATE_WORDS = "AbsentWord99`n"
        [void](Invoke-Child $shExe @($pScript)); $nlRc = $LASTEXITCODE
        $env:AIW_PRIVATE_WORDS = "AbsentA||AbsentB|"
        [void](Invoke-Child $shExe @($pScript)); $pipeRc = $LASTEXITCODE
        $env:AIW_PRIVATE_WORDS = "$secretToken`r"
        [void](Invoke-Child $shExe @($pScript)); $crRc = $LASTEXITCODE
        $env:AIW_PRIVATE_WORDS = ''
        $uPrefix = 'C:' + '\Users' + '\'
        $uCases = @($uPrefix + 'jane.doe\a', ('c:' + '\users' + '\john_smith\a'), ('C:' + '/Users' + '/john-doe/a'), ('C:' + '\\Users' + '\\alice\\a'), ($uPrefix + 'John Doe\a'))
        $missed = @()
        foreach ($uc in $uCases) {
            [IO.File]::WriteAllText((Join-Path $pWork 'note.txt'), "$uc`n")
            [void](Invoke-Child $shExe @($pScript))
            if ($LASTEXITCODE -eq 0) { $missed += $uc }
        }
        $pOk = ($badRc -ge 2) -and ($oneRc -eq 1) -and ($oneOut -match 'note\.txt:1') -and (-not $oneOut.Contains($secretToken)) -and ($nlRc -eq 0) -and ($pipeRc -eq 0) -and ($crRc -eq 1) -and ($missed.Count -eq 0)
        if (-not $pOk) { Write-Host "FAIL privacy-check.sh guard (badRc=$badRc oneRc=$oneRc nlRc=$nlRc pipeRc=$pipeRc crRc=$crRc leaked=$($oneOut.Contains($secretToken)) missed=$($missed.Count))"; $fail++ }
        else { Write-Host 'Privacy check tests OK (regex error, no-leak, CR/LF/empty alternation, Windows user paths)' }
    } finally { $env:AIW_PRIVATE_WORDS = $savedWords }
    $vAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'tools\verify.ps1'), [ref]$null, [ref]$null)
    $vSrc = [IO.File]::ReadAllText((Join-Path $root 'tools\verify.ps1'))
    $vOk = & {
        $vAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-VerifyStep' }, $true) | ForEach-Object { . ([scriptblock]::Create($_.Extent.Text)) }
        $global:LASTEXITCODE = 0
        $missingOk = -not (Invoke-VerifyStep (Join-Path $work 'no-such-verify-exe.exe') @() 'missing-step')
        return ($missingOk -and $vSrc -match '\$ErrorActionPreference\s*=\s*''Stop''' -and $vSrc -match 'Get-Command sh -CommandType Application')
    }
    if (-not $vOk) { Write-Host 'FAIL verify.ps1 guard (Invoke-VerifyStep / Application sh lookup)'; $fail++ }
    else { Write-Host 'Verify gate tests OK (fails on broken step invocation and filters sh to Application)' }
    }
    if ($picked -contains 'posix') {
    # Shared POSIX hourly release updater (#565): pure ASCII LF, valid POSIX sh, SIGTERM exits cleanly after releasing
    # run.lock, and crontab matching is anchored to end-of-line so prefix slugs never remove another widget's line.
    $shUpd = Join-Path $root 'shared\widget-release-update.sh'
    $shBytes = [IO.File]::ReadAllBytes($shUpd)
    $shAsciiLf = (@($shBytes | Where-Object { $_ -eq 13 -or $_ -ge 128 }).Count -eq 0)
    $shUpdPosix = $shUpd -replace '\\', '/'
    [void](Invoke-Child $shExe @('-n', $shUpdPosix)); $shSynRc = $LASTEXITCODE
    $shTestPath = Join-Path $work 'test-wru-sh.sh'
    $shTestBody = @'
#!/bin/sh
set -u
script=$1
root=$(mktemp -d 2>/dev/null || mktemp -d -t wrush)
trap 'rm -rf "$root"' EXIT
export SOLARITY_WIDGET_UPDATE_HOME="$root/home"
export SOLARITY_WIDGET_UPDATE_PLATFORM=linux
first="$root/first"; mkdir -p "$first" "$root/bin"
printf '## 1.0.0 (2026-12-01)\n' > "$first/CHANGELOG.md"
# 1. Anchored crontab matching: "Pantheon" never misreports or deletes "pantheon-usage-widget".
cronfile="$root/fake-crontab"
printf '15 * * * * /bin/sh /tmp/a.sh --run # solarity-widget-release-update:pantheon-usage-widget\n' > "$cronfile"
printf '#!/bin/sh\nexit 1\n' > "$root/bin/systemctl"
cat > "$root/bin/crontab" <<EOF
#!/bin/sh
if [ "\${1:-}" = -l ]; then cat "$cronfile" 2>/dev/null || exit 1; exit 0; fi
if [ "\${1:-}" = - ]; then cat > "$cronfile.new" && mv "$cronfile.new" "$cronfile"; exit 0; fi
exit 1
EOF
chmod 755 "$root/bin/systemctl" "$root/bin/crontab"
PATH="$root/bin:$PATH" SOLARITY_WIDGET_UPDATE_NO_TASK=1 sh "$script" --register --widget "Pantheon" --repo Solarity-AI/test-widget --installer linux/install.sh --source-dir "$first" >/dev/null 2>&1 || exit 11
st_prefix=$(PATH="$root/bin:$PATH" sh "$script" --status --widget "Pantheon" 2>&1)
printf '%s' "$st_prefix" | grep -q 'schedule: missing' || exit 12
PATH="$root/bin:$PATH" SOLARITY_WIDGET_UPDATE_NO_TASK=0 sh "$script" --register --widget "Pantheon" --repo Solarity-AI/test-widget --installer linux/install.sh --source-dir "$first" >/dev/null 2>&1 || exit 13
[ "$(grep -c -E '# solarity-widget-release-update:pantheon$' "$cronfile")" = 1 ] || exit 14
PATH="$root/bin:$PATH" SOLARITY_WIDGET_UPDATE_NO_TASK=0 sh "$script" --unregister --widget "Pantheon" >/dev/null 2>&1 || exit 15
[ "$(grep -c -F '# solarity-widget-release-update:pantheon-usage-widget' "$cronfile")" = 1 ] || exit 16
[ "$(grep -c -E '# solarity-widget-release-update:pantheon$' "$cronfile")" = 0 ] || exit 17
# 2. SIGTERM trap cleans run.lock and exits 143 instead of continuing unlocked.
sigbin="$root/sigbin"; mkdir -p "$sigbin"
printf '#!/bin/sh\nsleep 1\nprintf "{\"tag_name\":\"v2.0.0\"}\\n"\n' > "$sigbin/curl"
chmod 755 "$sigbin/curl"
SOLARITY_WIDGET_UPDATE_NO_TASK=1 sh "$script" --register --widget "SigTest" --repo Solarity-AI/test-widget --installer linux/install.sh --source-dir "$first" >/dev/null 2>&1 || exit 21
state="$root/home/sigtest"
before_res=$(sed -n 's/^lastResult=//p' "$state/config")
PATH="$sigbin:$PATH" SOLARITY_WIDGET_UPDATE_API="file:///nonexistent" sh "$script" --run --widget "SigTest" >/dev/null 2>&1 &
sig_pid=$!
sleep 0.2
kill -TERM "$sig_pid" 2>/dev/null || true
wait "$sig_pid"
sig_rc=$?
after_res=$(sed -n 's/^lastResult=//p' "$state/config")
[ "$sig_rc" = 143 ] || exit 22
[ ! -d "$state/run.lock" ] || exit 23
[ "$after_res" = "$before_res" ] || exit 24
exit 0
'@
    [IO.File]::WriteAllText($shTestPath, ($shTestBody -replace "`r`n", "`n"), (New-Object Text.UTF8Encoding($false)))
    $shTestOut = Invoke-Child $shExe @(($shTestPath -replace '\\', '/'), $shUpdPosix) | Out-String; $shTestRc = $LASTEXITCODE
    if (-not $shAsciiLf -or $shSynRc -ne 0 -or $shTestRc -ne 0) {
        Write-Host "FAIL widget-release-update.sh guard (asciiLf=$shAsciiLf synRc=$shSynRc testRc=$shTestRc) $shTestOut"; $fail++
    } else { Write-Host 'POSIX release updater tests OK (ASCII/LF, syntax, SIGTERM exit, anchored crontab)' }
    }
}
}

$suites = @(
    @{ name = 'Core'; file = 'test-widget-core.ps1'; dir = 'pantheon-widget' },
    @{ name = 'Updates'; file = 'test-widget-core.ps1'; dir = 'pantheon-widget'; filter = 'release updates*' },
    @{ name = 'Pantheon'; file = 'test-pantheon.ps1'; dir = 'pantheon-widget' }
)
$matchedTotal = 0
foreach ($s in @($suites | Where-Object { $picked -contains $_.name })) {
    $suiteArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot $s.file), '-Dir', (Join-Path $root $s.dir), '-Root', (Join-Path $work $s.name))
    $suiteFilter = if ($s.filter) { $s.filter } else { $Filter }
    if (-not [string]::IsNullOrWhiteSpace($suiteFilter)) { $suiteArgs += @('-Filter', $suiteFilter) }
    $out = Invoke-Child $ps $suiteArgs | Out-String -Width 250
    $sum = [regex]::Match($out, 'PASS=(\d+) FAIL=(\d+)')
    if (-not $sum.Success) { Write-Host $out; Write-Host "FAIL $($s.name) suite did not finish"; $fail++; continue }
    $pCnt = [int]$sum.Groups[1].Value; $fCnt = [int]$sum.Groups[2].Value
    $matchedTotal += ($pCnt + $fCnt)
    if (-not [string]::IsNullOrWhiteSpace($Filter)) {
        ($out -split "`r?`n") | Where-Object { $_ -match '^PASS\s' } | ForEach-Object { Write-Host $_.TrimEnd() }
    }
    ($out -split "`r?`n") | Where-Object { $_ -match '^FAIL\s' } | ForEach-Object { Write-Host $_.TrimEnd() }
    Write-Host ('{0,-11} {1} passed, {2} failed' -f $s.name, $pCnt, $fCnt)
    if ($fCnt -gt 0) { $fail++ }
    if ($pCnt + $fCnt -eq 0 -and [string]::IsNullOrWhiteSpace($Filter)) { Write-Host "FAIL $($s.name) ran no check"; $fail++ }
}
if (-not [string]::IsNullOrWhiteSpace($Filter) -and $matchedTotal -eq 0) {
    Write-Host "FAIL no checks matched -Filter '$Filter'"
    $fail++
}
if ([string]::IsNullOrWhiteSpace($Filter) -and ($picked -contains 'pantheon' -or -not $Parts)) {
    $fltHit = Invoke-Child $ps @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Suite', 'Pantheon', '-Filter', 'duplicate seat ids') | Out-String -Width 250
    $fltHitRc = $LASTEXITCODE
    $fltMiss = Invoke-Child $ps @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Suite', 'Pantheon', '-Filter', '__no_matching_check_674__') | Out-String -Width 250
    $fltMissRc = $LASTEXITCODE
    if ($fltHitRc -ne 0 -or $fltHit -notmatch 'Pantheon\s+1 passed, 0 failed' -or $fltMissRc -eq 0 -or $fltMiss -notmatch 'FAIL no checks matched') {
        Write-Host "FAIL single-test -Filter guard (hitRc=$fltHitRc missRc=$fltMissRc)"
        $fail++
    } else { Write-Host 'Single-test -Filter OK (runs matching check alone and fails on zero matches)' }
}
Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
if ($fail -gt 0) { Write-Host 'Some checks failed.'; exit 1 }
'All checks passed.'
