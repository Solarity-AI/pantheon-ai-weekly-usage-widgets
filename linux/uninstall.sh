#!/usr/bin/env sh
# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
# Disables and removes the AI Usage GNOME Shell extension and its settings and history.
uuid=aiusage@solarity-ai
gnome-extensions disable "$uuid" 2>/dev/null || true
# install.sh may have added the uuid to the enabled list itself (when GNOME couldn't enable it yet): take it out.
list=$(gsettings get org.gnome.shell enabled-extensions 2>/dev/null || true)
case "$list" in
  *"'$uuid'"*)
    new=$(printf '%s' "$list" | sed "s/'aiusage@solarity-ai'//; s/\[, */[/; s/, *, */, /; s/, *\]/]/")
    [ "$new" = "[]" ] && new="@as []"
    gsettings set org.gnome.shell enabled-extensions "$new" 2>/dev/null || true ;;
esac
rm -rf "${XDG_DATA_HOME:-$HOME/.local/share}/gnome-shell/extensions/$uuid" "${XDG_CONFIG_HOME:-$HOME/.config}/aiusage"
# The hourly release check that install.sh turned on: the repo's updater, else the copy in its state folder.
# Nothing registered is not an error.
updater="$(cd "$(dirname "$0")/.." && pwd)/shared/widget-release-update.sh"
[ -f "$updater" ] || updater="${SOLARITY_WIDGET_UPDATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}/solarity/widget-updates}/pantheon-usage-widget/widget-release-update.sh"
if [ -f "$updater" ]; then sh "$updater" --unregister --widget "Pantheon usage widget" >/dev/null 2>&1 || true; fi
printf '\033[32m✅ AI Usage removed, and its hourly release check is off.\033[0m\n'
