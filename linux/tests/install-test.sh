#!/usr/bin/env sh
# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
# Runs linux/install.sh against fake gnome-shell, gnome-extensions and gsettings in a temporary home.
# SOLARITY_WIDGET_UPDATE_NO_TASK=1: the hourly release check registers in the temporary state folder and never
# touches systemd or the crontab.
set -u
unset SOLARITY_WIDGET_UPDATE_HOME SOLARITY_WIDGET_UPDATE_TASK_FILE 2>/dev/null
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d); fails=0
mkdir -p "$tmp/bin"
check() { if printf '%s' "$2" | grep -q "$3"; then echo "PASS $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
fake() {   # fake <state> <enable exit code> <gnome-shell version>
  printf '#!/bin/sh\ncase "$1" in info) echo "  State: %s";; enable) exit %s;; esac\n' "$1" "$2" > "$tmp/bin/gnome-extensions"
  printf '#!/bin/sh\necho "GNOME Shell %s"\n' "$3" > "$tmp/bin/gnome-shell"
  printf '#!/bin/sh\nf=%s/gsettings.txt\ncase "$1" in get) cat "$f" 2>/dev/null || echo "@as []";; set) echo "$4" > "$f";; esac\n' "$tmp" > "$tmp/bin/gsettings"
  chmod +x "$tmp/bin/"*
}
state_home=$tmp/state
run() { HOME=$tmp XDG_DATA_HOME=$tmp/share XDG_STATE_HOME=$state_home SOLARITY_WIDGET_UPDATE_NO_TASK=1 PATH="$tmp/bin:$PATH" sh "$here/install.sh" 2>&1; }
updates=$tmp/state/solarity/widget-updates/pantheon-usage-widget
version=$(sed -n 's/^## \([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' "$here/../CHANGELOG.md" | head -n 1)
uninstall() { HOME=$tmp XDG_DATA_HOME=$tmp/share XDG_STATE_HOME=$tmp/state SOLARITY_WIDGET_UPDATE_NO_TASK=1 PATH="$tmp/bin:$PATH" sh "$1" 2>&1; }
ext=$tmp/share/gnome-shell/extensions/aiusage@solarity-ai

fake INITIALIZED 0 46.2
out=$(run)
check "first install says Enabled" "$out" "Enabled"
check "GNOME 46 gets the ES-module source" "$(cat "$ext/extension.js")" "^import GLib from"
# The hourly release check: a good install registers it with the repo's version (CHANGELOG.md).
check "a good install turns on the hourly release check" "$out" "Hourly release check is on"
check "the release check records version $version" "$(cat "$updates/config" 2>/dev/null)" "^version=$version$"
check "the release check records the repo and installer" "$(cat "$updates/config" 2>/dev/null)" "^installer=linux/install.sh$"
# A release check that cannot register (its state folder cannot be created) is a warning, never a failed install.
: > "$tmp/not-a-folder"; state_home=$tmp/not-a-folder/state
out=$(run); code=$?
check "a failing release check register warns" "$out" "hourly release check could not be turned on"
check "a failing release check register keeps the install good" "$code" "^0$"
state_home=$tmp/state
fake ACTIVE 0 46.2
out=$(run)
check "reinstall while active asks for a log-out" "$out" "Log out and back in to load the new version"

# #110: GNOME 42-44 load only legacy modules.
rm -rf "$tmp/share"
fake "" 1 42.9
out=$(run)
check "GNOME 42 converts the extension" "$out" "Converted for GNOME 42"
check "GNOME 42 copy defines init()" "$(cat "$ext/extension.js")" "^function init()"
check "GNOME 42 copy has no import lines" "$(grep -c '^import ' "$ext/extension.js")" "^0$"
check "a new extension is added to the enabled list" "$(cat "$tmp/gsettings.txt")" "\['aiusage@solarity-ai'\]"
echo "['other-extension@example.test']" > "$tmp/gsettings.txt"; rm -rf "$tmp/share"
out=$(run)
check "the enabled list keeps other extensions" "$(cat "$tmp/gsettings.txt")" "\['other-extension@example.test', 'aiusage@solarity-ai'\]"
check "it says to log out once" "$out" "Log out and back in once"
fake "" 1 41.0
out=$(run)
check "GNOME 41 is refused" "$out" "too old"

# TC-305: GNOME refuses an extension whose metadata doesn't list its version; don't claim success there.
fake "" 0 50.1
out=$(run)
check "GNOME newer than metadata is refused" "$out" "newer than this AI Usage version supports"

# TC-306: GNOME keeps the module it loaded in every state after a disable (INACTIVE on 45+, DISABLED on 42-44).
for st in INACTIVE DISABLED ERROR; do
  fake "$st" 0 46.2
  out=$(run)
  check "reinstall in state $st asks for a log-out" "$out" "Log out and back in to load the new version"
done

# QA-12: a failed legacy conversion leaves the working install in place instead of an empty folder.
rm -rf "$tmp/share"
fake INITIALIZED 0 46.2
run >/dev/null
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/gjs"; chmod +x "$tmp/bin/gjs"
fake ACTIVE 0 42.9
run >/dev/null
check "QA-12 a failed conversion keeps the installed copy" "$(cat "$ext/extension.js" 2>/dev/null)" "^import GLib from"
rm -f "$tmp/bin/gjs"

# TC-307: uninstall takes the uuid out of the enabled list that install.sh may have written.
echo "['other-extension@example.test', 'aiusage@solarity-ai']" > "$tmp/gsettings.txt"
check "the release check is registered before uninstall" "$([ -f "$updates/config" ] && echo yes)" "yes"
uninstall "$here/uninstall.sh" >/dev/null
check "uninstall keeps other extensions only" "$(cat "$tmp/gsettings.txt")" "^\['other-extension@example.test'\]$"
check "uninstall removes the extension folder" "$([ -d "$ext" ] && echo kept || echo gone)" "gone"
check "uninstall turns the hourly release check off" "$([ -d "$updates" ] && echo kept || echo gone)" "gone"
out=$(uninstall "$here/uninstall.sh"); code=$?
check "uninstall with nothing registered is no error" "$code" "^0$"
# An uninstall.sh without the repo's updater next to it uses the copy in the release check's state folder.
fake INITIALIZED 0 46.2
run >/dev/null
mkdir -p "$tmp/copy/linux"; cp "$here/uninstall.sh" "$tmp/copy/linux/"
uninstall "$tmp/copy/linux/uninstall.sh" >/dev/null
check "uninstall without the repo's updater uses the state folder's copy" "$([ -d "$updates" ] && echo kept || echo gone)" "gone"

rm -rf "$tmp"
echo "$fails failed"
[ "$fails" -eq 0 ]
