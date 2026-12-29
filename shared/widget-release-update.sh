#!/bin/sh
# widget-release-update.sh: keeps one Solarity widget on this Mac or Linux PC at its newest GitHub release.
# The widget's installer (linux/install.sh, macos/install.sh) runs "--register" at the end of every good install: this
# script copies itself and the widget's settings to its state folder and adds an hourly check, at the minute of the
# install (so every PC and widget asks GitHub at its own minute):
#   Linux: the systemd user timer "solarity-<widget>-release-update.timer" (Persistent: a check missed while the PC
#          was off runs at the next start); without a systemd user session, a crontab line instead.
#   macOS: the LaunchAgent "ai.solarity.<widget>.release-update" (launchd runs a check missed during sleep on wake).
# Each check asks GitHub for the repo's latest release (no sign-in: the repos are public). Only a release newer than
# the installed version is installed: it downloads the release's source archive over HTTPS, unpacks it and runs the
# widget's own installer from it, which keeps the user's settings. It never installs an older version.
# The widget's uninstaller runs "--unregister": the schedule and the state folder go.
# State folder: Linux ${XDG_STATE_HOME:-~/.local/state}/solarity/widget-updates/<widget>; macOS
# ~/Library/Application Support/Solarity/widget-updates/<widget>. Log: update.log there (last 500 lines kept).
# This file is the same in every Solarity widget repo (the Windows counterpart is widget-release-update.ps1).
#
# Usage:
#   widget-release-update.sh --register --widget "CI Widget" --repo Solarity-AI/github-actions-monitor-widget \
#                            --installer linux/install.sh [--source-dir <repo folder>] [--version 1.3.0] [--no-task]
#   widget-release-update.sh --run --widget "CI Widget"         check now, install a newer release
#   widget-release-update.sh --status --widget "CI Widget"      print the installed version, the schedule, the last check
#   widget-release-update.sh --unregister --widget "CI Widget"
# Tests set SOLARITY_WIDGET_UPDATE_API (the releases API base), SOLARITY_WIDGET_UPDATE_DOWNLOAD (the archive base,
# instead of https://github.com), SOLARITY_WIDGET_UPDATE_HOME (the folder that holds the state folders),
# SOLARITY_WIDGET_UPDATE_NO_TASK=1 (no schedule change), SOLARITY_WIDGET_UPDATE_PLATFORM (linux or macos) and
# SOLARITY_WIDGET_UPDATE_TASK_FILE (writes the schedule it would install there and installs nothing).
set -u

usage() { sed -n '2,/^set -u$/p' "$0" | sed '$d; s/^# \{0,1\}//'; }
mode=; widget=; repo=; installer=; source_dir=; version=; no_task=0
while [ $# -gt 0 ]; do
  case "$1" in
    --register) mode=register ;;
    --run) mode=run ;;
    --status) mode=status ;;
    --unregister) mode=unregister ;;
    --widget) widget=${2-}; shift ;;
    --repo) repo=${2-}; shift ;;
    --installer) installer=${2-}; shift ;;
    --source-dir) source_dir=${2-}; shift ;;
    --version) version=${2-}; shift ;;
    --no-task) no_task=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "widget-release-update: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
[ -n "$mode" ] || { usage >&2; exit 2; }
printf '%s' "$widget" | grep -q -E '^[A-Za-z0-9][A-Za-z0-9 ._-]{0,60}$' ||
  { echo 'widget-release-update: --widget needs a plain name such as "CI Widget"' >&2; exit 2; }

platform=${SOLARITY_WIDGET_UPDATE_PLATFORM:-}
if [ -z "$platform" ]; then
  case "$(uname -s)" in Darwin) platform=macos ;; *) platform=linux ;; esac
fi
slug=$(printf '%s' "$widget" | tr 'A-Z' 'a-z' | sed 's/[^a-z0-9][^a-z0-9]*/-/g; s/^-//; s/-$//')
home0=${SOLARITY_WIDGET_UPDATE_HOME:-}
if [ -z "$home0" ]; then
  if [ "$platform" = macos ]; then home0="$HOME/Library/Application Support/Solarity/widget-updates"
  else home0="${XDG_STATE_HOME:-$HOME/.local/state}/solarity/widget-updates"; fi
fi
state="$home0/$slug"
config="$state/config"
logf="$state/update.log"
self="$state/widget-release-update.sh"
api=${SOLARITY_WIDGET_UPDATE_API:-https://api.github.com/repos}
download=${SOLARITY_WIDGET_UPDATE_DOWNLOAD:-https://github.com}
task_file=${SOLARITY_WIDGET_UPDATE_TASK_FILE:-}
[ "${SOLARITY_WIDGET_UPDATE_NO_TASK:-}" = 1 ] && no_task=1
unit="solarity-$slug-release-update"
label="ai.solarity.$slug.release-update"
cron_mark="# solarity-widget-release-update:$slug"
cron_re="(^|[[:space:]])${cron_mark}\$"

log() {
  line="$(date '+%Y-%m-%d %H:%M:%S') $(printf '%-5s' "$1") $2"
  mkdir -p "$state" 2>/dev/null && printf '%s\n' "$line" >> "$logf" 2>/dev/null
  printf '%s\n' "$line"
}
trim_log() {
  [ -f "$logf" ] || return 0
  if [ "$(wc -l < "$logf")" -gt 500 ]; then tail -n 500 "$logf" > "$logf.tmp" && mv "$logf.tmp" "$logf"; fi
}
cfg_get() { [ -f "$config" ] && sed -n "s/^$1=//p" "$config" | head -n 1; }
# Writes every setting at once (key=value lines, values without newlines), through a temporary file.
cfg_save() {
  mkdir -p "$state"
  { printf 'widget=%s\nrepo=%s\ninstaller=%s\nversion=%s\ninstalledAt=%s\nlastCheck=%s\nlastResult=%s\n' \
      "$c_widget" "$c_repo" "$c_installer" "$c_version" "$c_installed" "$c_check" "$c_result"; } > "$config.tmp" &&
    mv "$config.tmp" "$config"
}
cfg_load() {
  c_widget=$(cfg_get widget); c_repo=$(cfg_get repo); c_installer=$(cfg_get installer); c_version=$(cfg_get version)
  c_installed=$(cfg_get installedAt); c_check=$(cfg_get lastCheck); c_result=$(cfg_get lastResult)
}
now() { date '+%Y-%m-%dT%H:%M:%S'; }

# "v1.10.0" or "1.10.0" -> "1.10.0"; anything else -> "".
plain_version() { printf '%s' "$1" | sed -n 's/^[[:space:]]*v\{0,1\}\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)[[:space:]]*$/\1/p'; }
# Exit 0 when version $1 is newer than $2 (missing parts count as 0).
is_newer() {
  awk -v a="$1" -v b="$2" 'BEGIN { split(a, x, "."); split(b, y, ".");
    for (i = 1; i <= 3; i++) { if (x[i] + 0 > y[i] + 0) exit 0; if (x[i] + 0 < y[i] + 0) exit 1 } exit 1 }'
}
# The version of a widget source folder: the newest numbered CHANGELOG.md heading ("## 1.3.0 (2026-11-28)").
source_version() {
  [ -n "$1" ] && [ -f "$1/CHANGELOG.md" ] || return 0
  sed -n 's/^##[[:space:]]*\[\{0,1\}v\{0,1\}\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' "$1/CHANGELOG.md" | head -n 1
}

# ---------- the hourly schedule ----------
schedule_text() {
  minute=$1
  if [ "$platform" = macos ]; then
    cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>/bin/sh</string><string>$self</string><string>--run</string><string>--widget</string><string>$widget</string></array>
  <key>StartCalendarInterval</key><dict><key>Minute</key><integer>$minute</integer></dict>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>/dev/null</string>
  <key>StandardErrorPath</key><string>/dev/null</string>
</dict></plist>
EOF
  else
    cat <<EOF
# $unit.service
[Unit]
Description=Installs the newest $widget release from github.com/$repo every hour (Solarity widget release updater)

[Service]
Type=oneshot
ExecStart=/bin/sh "$self" --run --widget "$widget"
TimeoutStartSec=30min
# $unit.timer
[Unit]
Description=Hourly $widget release check (Solarity widget release updater)

[Timer]
OnCalendar=*-*-* *:$(printf '%02d' "$minute"):00
Persistent=true

[Install]
WantedBy=timers.target
EOF
  fi
}

# Whether this widget's hourly check is already scheduled here.
has_schedule() {
  if [ -n "$task_file" ]; then [ -f "$task_file" ]; return; fi
  if [ "$platform" = macos ]; then [ -f "$HOME/Library/LaunchAgents/$label.plist" ]; return; fi
  [ -f "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$unit.timer" ] && return 0
  command -v crontab >/dev/null 2>&1 && crontab -l 2>/dev/null | grep -q -E "$cron_re"
}

add_schedule() {
  # An install that an hourly check started keeps the schedule it runs under: reloading the LaunchAgent (or the
  # timer) from inside its own run would stop this very check half way.
  if [ "${SOLARITY_WIDGET_UPDATE_RUN:-}" = 1 ] && has_schedule; then sched="kept as it was"; return 0; fi
  minute=$(date '+%M' | sed 's/^0//')
  text=$(schedule_text "$minute")
  if [ -n "$task_file" ]; then printf '%s\n' "$text" > "$task_file"; sched="written to $task_file"; return 0; fi
  if [ "$platform" = macos ]; then
    plist="$HOME/Library/LaunchAgents/$label.plist"
    mkdir -p "$(dirname "$plist")" || return 1
    printf '%s\n' "$text" > "$plist" || return 1
    uid=$(id -u)
    launchctl bootout "gui/$uid/$label" >/dev/null 2>&1 || true
    launchctl bootstrap "gui/$uid" "$plist" >/dev/null 2>&1 || launchctl load -w "$plist" >/dev/null 2>&1 || return 1
    sched="LaunchAgent $label"; return 0
  fi
  if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
    dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
    mkdir -p "$dir" || return 1
    printf '%s\n' "$text" | sed -n "/^# $unit.service\$/,/^# $unit.timer\$/p" | sed '1d;$d' > "$dir/$unit.service" || return 1
    printf '%s\n' "$text" | sed -n "/^# $unit.timer\$/,\$p" | sed '1d' > "$dir/$unit.timer" || return 1
    systemctl --user daemon-reload >/dev/null 2>&1 || return 1
    systemctl --user enable --now "$unit.timer" >/dev/null 2>&1 || return 1
    remove_cron
    sched="systemd user timer $unit.timer"; return 0
  fi
  command -v crontab >/dev/null 2>&1 || return 1
  q=$(printf '%s' "$self" | sed "s/'/'\\\\''/g")
  { crontab -l 2>/dev/null | grep -v -E "$cron_re"
    printf "%s * * * * /bin/sh '%s' --run --widget '%s' >/dev/null 2>&1 %s\n" "$minute" "$q" "$widget" "$cron_mark"; } | crontab - || return 1
  sched="crontab line"
}

remove_cron() {
  command -v crontab >/dev/null 2>&1 || return 0
  if crontab -l 2>/dev/null | grep -q -E "$cron_re"; then
    crontab -l 2>/dev/null | grep -v -E "$cron_re" | crontab - 2>/dev/null || true
  fi
}

remove_schedule() {
  if [ "$platform" = macos ]; then
    plist="$HOME/Library/LaunchAgents/$label.plist"
    launchctl bootout "gui/$(id -u)/$label" >/dev/null 2>&1 || launchctl unload "$plist" >/dev/null 2>&1 || true
    rm -f "$plist"
    return 0
  fi
  if command -v systemctl >/dev/null 2>&1; then
    systemctl --user disable --now "$unit.timer" >/dev/null 2>&1 || true
    dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
    rm -f "$dir/$unit.timer" "$dir/$unit.service"
    systemctl --user daemon-reload >/dev/null 2>&1 || true
  fi
  remove_cron
}

# ---------- --register: called by the widget's installer ----------
if [ "$mode" = register ]; then
  for p in repo installer; do
    eval "v=\$$p"
    [ -n "$v" ] || { echo "widget-release-update: --register needs --$p" >&2; exit 2; }
  done
  printf '%s' "$repo" | grep -q -E '^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$' || { echo 'widget-release-update: --repo must be owner/name' >&2; exit 2; }
  case "$installer" in /*|*..*) echo 'widget-release-update: --installer must be a path inside the repo' >&2; exit 2 ;; esac
  [ -n "$version" ] || version=$(source_version "$source_dir")
  version=$(plain_version "$version"); [ -n "$version" ] || version=0.0.0   # unknown: the next release installs
  mkdir -p "$state" || { echo "widget-release-update: cannot create $state" >&2; exit 1; }
  # A new file, then a rename: a check that is running this script keeps reading the old copy.
  if [ "$0" != "$self" ]; then cp "$0" "$self.tmp" && chmod 755 "$self.tmp" && mv "$self.tmp" "$self" || exit 1; fi
  cfg_load
  c_widget=$widget; c_repo=$repo; c_installer=$installer; c_version=$version; c_installed=$(now)
  cfg_save || exit 1
  if [ "$no_task" = 1 ] && [ -z "$task_file" ]; then log OK "$widget $version: registered (no schedule: --no-task)"; trim_log; exit 0; fi
  if ! add_schedule; then
    log FAIL "$widget $version: the hourly release check could not be added (no systemd user session, crontab or launchctl)"
    trim_log; exit 1
  fi
  log OK "$widget $version: hourly release check is on ($sched)"
  trim_log; exit 0
fi

# ---------- --unregister: called by the widget's uninstaller ----------
if [ "$mode" = unregister ]; then
  [ "$no_task" = 1 ] || remove_schedule
  rm -rf "$state"
  echo "$widget release updates are off."
  exit 0
fi

[ -f "$config" ] || { echo "widget-release-update: $widget is not registered here (run its installer once)" >&2; exit 3; }
cfg_load

# ---------- --status ----------
if [ "$mode" = status ]; then
  echo "$widget: installed $c_version, repo $c_repo"
  if [ "$platform" = macos ]; then
    [ -f "$HOME/Library/LaunchAgents/$label.plist" ] && echo "schedule: LaunchAgent $label, every hour" || echo "schedule: missing"
  elif command -v systemctl >/dev/null 2>&1 && systemctl --user is-enabled "$unit.timer" >/dev/null 2>&1; then
    echo "schedule: $unit.timer, next $(systemctl --user show "$unit.timer" -p NextElapseUSecRealtime --value 2>/dev/null)"
  elif command -v crontab >/dev/null 2>&1 && crontab -l 2>/dev/null | grep -q -E "$cron_re"; then
    echo "schedule: crontab line, every hour"
  else echo "schedule: missing"; fi
  echo "last check: $c_check $c_result"
  exit 0
fi

# ---------- --run: the hourly check ----------
lock="$state/run.lock"
if ! mkdir "$lock" 2>/dev/null; then
  # A lock older than the 30-minute limit belongs to a check that died: take it over.
  if [ -n "$(find "$lock" -maxdepth 0 -mmin +30 2>/dev/null)" ]; then rm -rf "$lock"; mkdir "$lock" 2>/dev/null || exit 0
  else log INFO "$widget: another check is running"; exit 0; fi
fi
trap 'rm -rf "$lock"' EXIT
trap 'rm -rf "$lock"; trap - EXIT; exit 130' INT
trap 'rm -rf "$lock"; trap - EXIT; exit 143' TERM
fail() {
  cfg_load; c_check=$(now); c_result="failed: $1"; cfg_save
  log FAIL "$widget: $1"; trim_log; exit 1
}
fetch() { curl -fsSL --proto '=https,file' --max-time "$1" -A solarity-widget-release-update "$2"; }

c_check=$(now)
have=$(plain_version "$c_version"); [ -n "$have" ] || have=0.0.0
command -v curl >/dev/null 2>&1 || fail "curl is not installed"
json=$(fetch 60 "$api/$c_repo/releases/latest" 2>/dev/null)
tag=$(printf '%s' "$json" | tr -d '\r\n' | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
if [ -z "$tag" ] && [ -z "${SOLARITY_WIDGET_UPDATE_API:-}" ]; then
  # The API allows 60 calls an hour per address without sign-in: the release page's redirect names the newest tag too.
  final=$(curl -fsSL -o /dev/null -w '%{url_effective}' --max-time 60 -A solarity-widget-release-update "https://github.com/$c_repo/releases/latest" 2>/dev/null)
  tag=$(printf '%s' "$final" | sed -n 's|.*/releases/tag/\([^/?#]*\)$|\1|p')
fi
[ -n "$tag" ] || fail "GitHub did not answer with a latest release of $c_repo"
want=$(plain_version "$tag")
[ -n "$want" ] || fail "the latest release tag '$tag' is not a version"
if ! is_newer "$want" "$have"; then
  c_result="up to date ($c_version, latest release $tag)"; cfg_save
  log OK "$widget: $c_result"; trim_log; exit 0
fi
log INFO "$widget: installing $tag (was $c_version)"

rel="$state/releases"; work="$rel/$tag.download"; dest="$rel/$tag"
rm -rf "$work"; mkdir -p "$work/src" || fail "cannot create $work"
fetch 300 "$download/$c_repo/archive/refs/tags/$tag.tar.gz" > "$work/source.tar.gz" 2>/dev/null || fail "could not download the source of $tag"
tar -xzf "$work/source.tar.gz" -C "$work/src" 2>/dev/null || fail "the source archive of $tag did not unpack"
top=$(find "$work/src" -mindepth 1 -maxdepth 1 -type d | head -n 1)
[ -n "$top" ] && [ -f "$top/$c_installer" ] || fail "release $tag has no $c_installer"
rm -rf "$dest"; mv "$top" "$dest" || fail "cannot move $tag into place"
rm -rf "$work"

# The installer runs as from a terminal, with no input; its output goes to a file and its last lines to the log.
inst="$dest/$c_installer"
case "$(head -n 1 "$inst")" in *bash*) shell=bash ;; *) shell=sh ;; esac
out="$state/installer-output.txt"
(cd "$dest" && SOLARITY_WIDGET_UPDATE_RUN=1 "$shell" "$inst" < /dev/null > "$out" 2>&1)
code=$?
tail -n 15 "$out" 2>/dev/null | while IFS= read -r l; do log INFO "  $l" > /dev/null; done
# A good install runs --register, which records the new version: that is the proof it worked.
cfg_load
after=$(plain_version "$c_version"); [ -n "$after" ] || after=0.0.0
if is_newer "$want" "$after"; then
  [ "$code" -eq 0 ] || fail "the $tag installer failed (exit $code); the installed widget stays as it was"
  c_version=$want   # an installer that does not register (an older release): its exit code is the only proof
fi
c_check=$(now); c_result="installed $tag"; cfg_save
log OK "$widget: installed $tag"
# Older unpacked releases go; the current one stays.
for d in "$rel"/*; do [ -d "$d" ] && [ "$d" != "$dest" ] && rm -rf "$d"; done
trim_log
exit 0
