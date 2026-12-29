#!/usr/bin/env sh
# SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
# SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
# Fails when a tracked file names a private machine, runner or repo. Examples in this repo use invented names;
# real names live only outside the repo. The words come from AIW_PRIVATE_WORDS
# ("a|b|c", case-insensitive): a CI secret in this repo, or the owner's shell. Without it only the generic checks run.
set -u
cd "$(dirname "$0")/.." || exit 1
fail=0
if [ -n "${AIW_PRIVATE_WORDS:-}" ]; then
  # Strip CR, turn newlines into alternations, and drop empty branches ("a||b", trailing "|") so pasted CI secrets
  # never match every line or miss matches due to trailing \r.
  words=$(printf '%s' "$AIW_PRIVATE_WORDS" | tr -d '\r' | tr '\n' '|' | sed 's/|\{2,\}/|/g; s/^|//; s/|$//')
  if [ -z "$words" ]; then
    echo "privacy-check: AIW_PRIVATE_WORDS is empty after trimming, private-name scan skipped"
  else
    hits=$(git grep -I -n -i -E -e "$words" --)
    rc=$?
    if [ "$rc" -ge 2 ]; then
      echo "privacy-check: private-name scan failed (exit $rc)" >&2
      exit 2
    fi
    if [ -n "$hits" ]; then echo "$hits" | cut -d: -f1,2 | head -20; echo "privacy-check: private names found (file:line above)"; fail=1; fi
  fi
else
  echo "privacy-check: AIW_PRIVATE_WORDS not set, private-name scan skipped"
fi
# Generic: no tokens and no Windows user folders in tracked files.
hits=$(git grep -I -n -E -e 'gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|[Cc]:(\\\\|\\|/)([Uu][Ss][Ee][Rr][Ss])(\\\\|\\|/)[A-Za-z0-9._-]+( [A-Za-z0-9._-]+)?(\\\\|\\|/)' -- ':!tools/privacy-check.sh')
rc=$?
if [ "$rc" -ge 2 ]; then
  echo "privacy-check: generic scan failed (exit $rc)" >&2
  exit 2
fi
if [ -n "$hits" ]; then echo "$hits" | cut -d: -f1,2 | head -20; echo "privacy-check: token or user folder found (file:line above)"; fail=1; fi
[ "$fail" -eq 0 ] && echo "privacy-check: clean, $(git ls-files | wc -l | tr -d ' ') tracked files"
exit $fail
