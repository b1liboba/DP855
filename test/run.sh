#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# DP855 flasher — test runner. Runs every test/t_*.sh in a fresh shell, collects
# TAP lines (ok / not ok / skip), prints a summary and exits non-zero on any failure.
# Self-contained: no secrets, no network, no hardware. Usage: sh test/run.sh (or: make test)
set -u
TESTDIR=$(cd "$(dirname "$0")" && pwd); export TESTDIR
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

found=0
for t in "$TESTDIR"/t_*.sh; do
  [ -f "$t" ] || continue
  found=1
  printf '# %s\n' "$(basename "$t")"
  sh "$t" 2>>"$tmp/err"
done >"$tmp/out"
[ "$found" = 1 ] || { echo "no tests found in $TESTDIR" >&2; exit 1; }

sed 's/^/  /' "$tmp/out"
P=$(grep -c '^ok - '     "$tmp/out" || true)
F=$(grep -c '^not ok - ' "$tmp/out" || true)
S=$(grep -c '^skip - '   "$tmp/out" || true)
echo "------------------------------------------------------------"
printf 'TOTAL: %s passed, %s failed, %s skipped\n' "$P" "$F" "$S"
if [ "$F" != 0 ]; then
  [ -s "$tmp/err" ] && { echo "--- stderr from tests ---"; cat "$tmp/err"; }
  exit 1
fi
exit 0
