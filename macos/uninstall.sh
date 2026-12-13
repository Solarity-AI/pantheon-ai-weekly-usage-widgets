#!/bin/bash
# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
# Stops the Claude usage menu-bar widget and removes the app, its LaunchAgent and (unless --keep-data) its
# settings and history. The Claude Code sign-in is never touched.
set -uo pipefail
green=$'\e[32m'; off=$'\e[0m'
label="ai.solarity.claude-usage-widget"
launchctl bootout "gui/$(id -u)/$label" 2>/dev/null
pkill -f "Claude Usage.app/Contents/MacOS/ClaudeUsage" 2>/dev/null
rm -f "$HOME/Library/LaunchAgents/$label.plist"
rm -rf "$HOME/Applications/Claude Usage.app"
[ "${1:-}" = "--keep-data" ] || rm -rf "$HOME/Library/Application Support/ClaudeUsageWidget"
# The hourly release check that install.sh turned on: the repo's updater, else the copy in its state folder.
# Nothing registered is not an error.
updater="$(cd "$(dirname "$0")/.." && pwd)/shared/widget-release-update.sh"
[ -f "$updater" ] || updater="${SOLARITY_WIDGET_UPDATE_HOME:-$HOME/Library/Application Support/Solarity/widget-updates}/pantheon-usage-widget/widget-release-update.sh"
if [ -f "$updater" ]; then sh "$updater" --unregister --widget "Pantheon usage widget" >/dev/null 2>&1 || true; fi
echo "${green}✅ Claude usage widget removed, and its hourly release check is off${off}"
