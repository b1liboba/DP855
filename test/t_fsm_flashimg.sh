#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# Functional test for rev7#1: flashimg must REFUSE a missing / empty image BEFORE the first erase,
# instead of reading it as 0 sectors and still printing OK (which would send the engine on to burn an
# UN-written panel). These cases fail at the up-front image check, so no write FSM emulation is needed;
# a trivial executable stub is enough to pass the "tconctl present" gate at the top of the script.
. "$TESTDIR/lib.sh"
sandbox_init
FSM="$SRC/tconctl_fsm.sh"
WORK="$SB/w"; mkdir -p "$WORK"
TC="$SB/tc_stub"; printf '#!/bin/sh\nexit 0\n' > "$TC"; chmod +x "$TC"
run(){ env TCONCTL="$TC" TCON_WORK="$WORK" bash "$FSM" flashimg "$1" 2>"$WORK/err"; }

# --- missing image -> FAIL (the core rev7 hazard: a vanished WORK must NOT read as OK) ---
out=$(run "$WORK/does_not_exist.bin"); rc=$?
assert_eq       "flashimg: missing image -> FAIL"       "FAIL" "$out"
assert_rc       "flashimg: missing image -> rc 1"       1 "$rc"
assert_contains "flashimg: missing image -> diagnostic" "$(cat "$WORK/err" 2>/dev/null)" "image missing or empty"

# --- empty image -> FAIL ---
: > "$WORK/empty.bin"
out=$(run "$WORK/empty.bin"); rc=$?
assert_eq       "flashimg: empty image -> FAIL"         "FAIL" "$out"
assert_rc       "flashimg: empty image -> rc 1"         1 "$rc"
# (a VALID image reaching the write FSM is not exercised here — the stub can't emulate erase/wrpage; the
#  '397312 / 5000-byte images pass' case was checked on the reviewer's stand and is a guard in t_burn_safety.)

sandbox_done
