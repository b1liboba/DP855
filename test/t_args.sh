#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# Arguments & exit codes: engine -h/--help prints usage and exits 0, an unknown argument exits 2;
# runner --version prints the version and exits 0.
# These paths run before any preflight/system call, so no fakes are needed.
. "$TESTDIR/lib.sh"

out=$(bash "$SRC/tcon_flasher_av.sh" -h 2>&1); rc=$?
assert_rc       "engine -h exits 0"        0 "$rc"
assert_contains "engine -h prints usage"   "$out" "Usage:"

out=$(bash "$SRC/tcon_flasher_av.sh" --help 2>&1); rc=$?
assert_rc       "engine --help exits 0"    0 "$rc"

bash "$SRC/tcon_flasher_av.sh" --bogus-arg >/dev/null 2>&1
assert_rc       "engine unknown arg exits 2" 2 "$?"

# runner --version: handled before any preflight/system call, so it runs anywhere
out=$(bash "$SRC/run.sh" --version 2>&1); rc=$?
assert_rc       "runner --version exits 0"    0 "$rc"
assert_contains "runner --version prints ver" "$out" "DP855 Panel Bind"
