#!/bin/sh
# widget-release-update-test.sh: checks the Solarity widget release updater for macOS and Linux
# (widget-release-update.sh) with fake GitHub releases on disk: register, the hourly schedule it writes for systemd and
# launchd, up to date, install a newer release, numeric version order, never downgrade, a failing installer, a release
# without the installer, the run lock, bad arguments and unregister. No network, no schedule change. Exit 0 = all passed.
# Usage: sh widget-release-update-test.sh [path to widget-release-update.sh]
set -u
here=$(cd "$(dirname "$0")" && pwd)
script=${1:-$here/widget-release-update.sh}
script=$(cd "$(dirname "$script")" && pwd)/$(basename "$script")
pass=0; fails=0
check() { if [ "$1" = 0 ]; then pass=$((pass + 1)); echo "PASS $2"; else fails=$((fails + 1)); echo "FAIL $2"; [ -f "$state/update.log" ] && tail -n 4 "$state/update.log" | sed 's/^/    /'; fi; }
ok() { "$@" >/dev/null 2>&1; echo $?; }
root=$(mktemp -d 2>/dev/null || mktemp -d -t wrutest)
trap 'rm -rf "$root"' EXIT INT TERM
# file:// addresses for curl (Git for Windows' curl needs the drive letter form).
furl() { p=$(cd "$1" && { pwd -W 2>/dev/null || pwd; }); case "$p" in /*) echo "file://$p" ;; *) echo "file:///$p" ;; esac; }
mkdir -p "$root/home" "$root/api" "$root/dl"
export SOLARITY_WIDGET_UPDATE_HOME="$root/home" SOLARITY_WIDGET_UPDATE_NO_TASK=1
SOLARITY_WIDGET_UPDATE_API=$(furl "$root/api"); SOLARITY_WIDGET_UPDATE_DOWNLOAD=$(furl "$root/dl")
export SOLARITY_WIDGET_UPDATE_API SOLARITY_WIDGET_UPDATE_DOWNLOAD
unset SOLARITY_WIDGET_UPDATE_TASK_FILE SOLARITY_WIDGET_UPDATE_PLATFORM 2>/dev/null
tag8=$(date +%s | tail -c 7)
w="Test Widget $tag8"
state="$root/home/test-widget-$tag8"
reg="--widget|$w|--repo|Solarity-AI/test-widget|--installer|linux/install.sh"
upd() { sh "$script" "$@"; }
cfg() { sed -n "s/^$1=//p" "$state/config"; }

# A fake release: the source archive (CHANGELOG.md, the updater, an installer that leaves a marker and, unless
# $3 is "noreg", registers like a real one) and the API answer naming it the latest.
release() {
  tag=$1; code=${2:-0}; mode=${3:-reg}; v=$(printf '%s' "$tag" | sed 's/^v//')
  src="$root/build/test-widget-$v"; rm -rf "$root/build"; mkdir -p "$src/linux"
  printf '# Changelog\n\n## Unreleased\n\n## %s (2026-12-01)\n' "$v" > "$src/CHANGELOG.md"
  cp "$script" "$src/widget-release-update.sh"
  if [ "$mode" != noinst ]; then
    {
      echo '#!/bin/sh'
      echo "echo installed > \"$root/installed-$tag\""
      echo 'echo "installer ran"'
      [ "$mode" = reg ] && [ "$code" = 0 ] && echo "sh \"\$(dirname \"\$0\")/../widget-release-update.sh\" --register --widget \"$w\" --repo Solarity-AI/test-widget --installer linux/install.sh --source-dir \"\$(dirname \"\$0\")/..\""
      echo "exit $code"
    } > "$src/linux/install.sh"
  fi
  mkdir -p "$root/dl/Solarity-AI/test-widget/archive/refs/tags" "$root/api/Solarity-AI/test-widget/releases"
  (cd "$root/build" && tar -czf "$root/dl/Solarity-AI/test-widget/archive/refs/tags/$tag.tar.gz" "test-widget-$v")
  printf '{\n  "tag_name": "%s",\n  "draft": false,\n  "prerelease": false\n}\n' "$tag" > "$root/api/Solarity-AI/test-widget/releases/latest"
}
run() { (IFS='|'; set -f; upd --register $reg "$@"); }

# --- register
first="$root/first"; mkdir -p "$first"
printf '## Unreleased\n\n## 1.2.0 (2026-11-28)\n## 1.1.0\n' > "$first/CHANGELOG.md"
run --source-dir "$first" >/dev/null 2>&1
check $? 'register succeeds'
check "$([ "$(cfg version)" = 1.2.0 ]; echo $?)" 'register reads the newest numbered CHANGELOG version'
check "$([ -f "$state/widget-release-update.sh" ]; echo $?)" 'register copies the updater next to its settings'
check "$([ "$(cfg repo)" = Solarity-AI/test-widget ] && [ "$(cfg installer)" = linux/install.sh ]; echo $?)" 'register keeps the repo and the installer path'

# --- the hourly schedule, written to a file instead of installed
for p in linux macos; do
  f="$root/task-$p.txt"
  out=$(SOLARITY_WIDGET_UPDATE_TASK_FILE="$f" SOLARITY_WIDGET_UPDATE_PLATFORM=$p run --source-dir "$first" 2>&1)
  m=$(date '+%M' | sed 's/^0//'); m1=$(( (m + 59) % 60 ))
  check "$(printf '%s' "$out" | grep -q 'hourly release check is on'; echo $?)" "$p: register says the hourly release check is on"
  if [ "$p" = linux ]; then
    check "$(grep -q -E "^OnCalendar=\*-\*-\* \*:($(printf '%02d' "$m")|$(printf '%02d' "$m1")):00\$" "$f"; echo $?)" 'linux: the timer fires every hour at the install minute'
    check "$(grep -q '^Persistent=true$' "$f"; echo $?)" 'linux: a check missed while the PC was off runs at the next start'
    check "$(grep -q -F "ExecStart=/bin/sh \"$state/widget-release-update.sh\" --run --widget \"$w\"" "$f"; echo $?)" 'linux: the service runs the copied updater with --run for this widget'
    check "$(grep -q '^TimeoutStartSec=30min$' "$f"; echo $?)" 'linux: a check is stopped after 30 min'
  else
    check "$(grep -q -E "<key>StartCalendarInterval</key><dict><key>Minute</key><integer>($m|$m1)</integer>" "$f"; echo $?)" 'macos: the LaunchAgent runs every hour at the install minute'
    check "$(grep -q -F "<string>$state/widget-release-update.sh</string><string>--run</string><string>--widget</string><string>$w</string>" "$f"; echo $?)" 'macos: the LaunchAgent runs the copied updater with --run for this widget'
  fi
done

# An install started by an hourly check keeps the schedule it runs under (reloading it would stop that check).
f="$root/task-linux.txt"; printf 'keep me\n' > "$f"
out=$(SOLARITY_WIDGET_UPDATE_RUN=1 SOLARITY_WIDGET_UPDATE_TASK_FILE="$f" SOLARITY_WIDGET_UPDATE_PLATFORM=linux run --source-dir "$first" 2>&1)
check "$([ "$(cat "$f")" = 'keep me' ] && printf '%s' "$out" | grep -q 'kept as it was'; echo $?)" 'an update run keeps the schedule it runs under'

# --- checks
release v1.2.0
upd --run --widget "$w" >/dev/null 2>&1
check "$([ $? = 0 ] && cfg lastResult | grep -q '^up to date'; echo $?)" 'the same release is up to date'
check "$([ ! -f "$root/installed-v1.2.0" ]; echo $?)" 'an up-to-date check runs no installer'

release v1.10.0
upd --run --widget "$w" >/dev/null 2>&1
check "$([ $? = 0 ] && [ -f "$root/installed-v1.10.0" ]; echo $?)" '1.10.0 is newer than 1.2.0: its installer runs'
check "$([ "$(cfg version)" = 1.10.0 ] && [ "$(cfg lastResult)" = 'installed v1.10.0' ]; echo $?)" 'the installer registers the new version'
check "$([ -d "$state/releases/v1.10.0" ] && [ ! -d "$state/releases/v1.10.0.download" ]; echo $?)" 'the unpacked release stays, the download folder goes'
check "$(grep -q 'installer ran' "$state/update.log"; echo $?)" "the installer's output goes to update.log"

release v1.9.0
upd --run --widget "$w" >/dev/null 2>&1
check "$([ ! -f "$root/installed-v1.9.0" ] && [ "$(cfg version)" = 1.10.0 ]; echo $?)" 'an older release never installs'

release v1.11.0 1 noreg
upd --run --widget "$w" >/dev/null 2>&1
check "$([ $? = 1 ] && [ "$(cfg version)" = 1.10.0 ] && cfg lastResult | grep -q 'installer failed (exit 1)'; echo $?)" 'a failing installer keeps the installed version and says so'
check "$(grep -q 'FAIL' "$state/update.log"; echo $?)" 'failures go to update.log'

release v1.12.0 0 noreg
upd --run --widget "$w" >/dev/null 2>&1
check "$([ $? = 0 ] && [ "$(cfg version)" = 1.12.0 ]; echo $?)" 'an installer that does not register: exit 0 records the release version'

release v1.13.0 0 noinst
upd --run --widget "$w" >/dev/null 2>&1
check "$([ $? = 1 ] && cfg lastResult | grep -q 'has no linux/install.sh'; echo $?)" 'a release without the installer installs nothing'
check "$([ -d "$state/releases/v1.10.0" ] || [ -d "$state/releases/v1.12.0" ]; echo $?)" 'older unpacked releases are cleaned only after a good install'

printf '{ "tag_name": "nightly" }\n' > "$root/api/Solarity-AI/test-widget/releases/latest"
upd --run --widget "$w" >/dev/null 2>&1
check "$([ $? = 1 ] && cfg lastResult | grep -q 'is not a version'; echo $?)" 'a tag that is not a version installs nothing'

rm -f "$root/api/Solarity-AI/test-widget/releases/latest"
upd --run --widget "$w" >/dev/null 2>&1
check "$([ $? = 1 ] && cfg lastResult | grep -q 'did not answer'; echo $?)" 'no answer from GitHub is a failure in update.log'

release v2.0.0
mkdir "$state/run.lock"
out=$(upd --run --widget "$w" 2>&1)
check "$([ $? = 0 ] && printf '%s' "$out" | grep -q 'another check is running' && [ ! -f "$root/installed-v2.0.0" ]; echo $?)" 'a running check makes a second one stop'
rmdir "$state/run.lock"

upd --status --widget "$w" > "$root/status.txt" 2>&1
check "$(grep -q "installed 1.12.0, repo Solarity-AI/test-widget" "$root/status.txt"; echo $?)" 'status prints the installed version and the repo'

# --- bad arguments
check "$([ "$(ok upd --run --widget 'bad/name')" = 2 ]; echo $?)" 'a widget name with a slash is refused'
check "$([ "$(ok upd --register --widget "$w" --repo 'not a repo' --installer linux/install.sh)" = 2 ]; echo $?)" 'a repo that is not owner/name is refused'
check "$([ "$(ok upd --register --widget "$w" --repo Solarity-AI/test-widget --installer ../x.sh)" = 2 ]; echo $?)" 'an installer path outside the repo is refused'
check "$([ "$(ok upd --run --widget 'Never Registered')" = 3 ]; echo $?)" 'a check for an unregistered widget says so (exit 3)'

# --- SIGTERM exits immediately after releasing run.lock instead of continuing unlocked
sigbin="$root/sigbin"; mkdir -p "$sigbin"
cat > "$sigbin/curl" <<'EOF'
#!/bin/sh
sleep 1
printf '{"tag_name":"v2.0.0"}\n'
EOF
chmod 755 "$sigbin/curl"
before_res=$(cfg lastResult)
PATH="$sigbin:$PATH" sh "$script" --run --widget "$w" >/dev/null 2>&1 &
sig_pid=$!
sleep 0.2
kill -TERM "$sig_pid" 2>/dev/null || true
wait "$sig_pid"
sig_rc=$?
check "$([ "$sig_rc" = 143 ] && [ ! -d "$state/run.lock" ] && [ "$(cfg lastResult)" = "$before_res" ] && [ ! -f "$root/installed-v2.0.0" ]; echo $?)" 'SIGTERM stops --run cleanly, removes run.lock, and does not keep executing unlocked'

# --- crontab marker matching is end-of-line anchored (a shorter slug never deletes a longer widget's cron line)
cronbin="$root/cronbin"; mkdir -p "$cronbin"
cronfile="$root/fake-crontab"
printf '15 * * * * /bin/sh /tmp/a.sh --run # solarity-widget-release-update:pantheon-usage-widget\n' > "$cronfile"
cat > "$cronbin/systemctl" <<'EOF'
#!/bin/sh
exit 1
EOF
cat > "$cronbin/crontab" <<EOF
#!/bin/sh
if [ "\${1:-}" = -l ]; then cat "$cronfile" 2>/dev/null || exit 1; exit 0; fi
if [ "\${1:-}" = - ]; then cat > "$cronfile.new" && mv "$cronfile.new" "$cronfile"; exit 0; fi
exit 1
EOF
chmod 755 "$cronbin/systemctl" "$cronbin/crontab"
PATH="$cronbin:$PATH" SOLARITY_WIDGET_UPDATE_NO_TASK=1 SOLARITY_WIDGET_UPDATE_PLATFORM=linux upd --register --widget "Pantheon" --repo Solarity-AI/test-widget --installer linux/install.sh --source-dir "$first" >/dev/null 2>&1
st_prefix=$(PATH="$cronbin:$PATH" SOLARITY_WIDGET_UPDATE_PLATFORM=linux upd --status --widget "Pantheon" 2>&1)
PATH="$cronbin:$PATH" SOLARITY_WIDGET_UPDATE_NO_TASK=0 SOLARITY_WIDGET_UPDATE_PLATFORM=linux upd --register --widget "Pantheon" --repo Solarity-AI/test-widget --installer linux/install.sh --source-dir "$first" >/dev/null 2>&1
st_added=$(grep -c -E '# solarity-widget-release-update:pantheon$' "$cronfile" || true)
PATH="$cronbin:$PATH" SOLARITY_WIDGET_UPDATE_NO_TASK=0 SOLARITY_WIDGET_UPDATE_PLATFORM=linux upd --unregister --widget "Pantheon" >/dev/null 2>&1
st_kept=$(grep -c -F '# solarity-widget-release-update:pantheon-usage-widget' "$cronfile" || true)
st_gone=$(grep -c -E '# solarity-widget-release-update:pantheon$' "$cronfile" || true)
check "$(printf '%s' "$st_prefix" | grep -q 'schedule: missing' && [ "$st_added" = 1 ] && [ "$st_kept" = 1 ] && [ "$st_gone" = 0 ]; echo $?)" 'crontab matching is anchored so a prefix slug never misreports or removes another widget'

# --- unregister
upd --unregister --widget "$w" >/dev/null 2>&1
check "$([ $? = 0 ] && [ ! -d "$state" ]; echo $?)" 'unregister removes the state folder'

echo "$pass passed, $fails failed"
[ "$fails" = 0 ]
