#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# Regression guards for the critical burn-safety fixes (code-review bugs #1-4, #6; rev5 #1/#2).
# Covered FUNCTIONALLY elsewhere: bug #1 (DASH_SELFTEST parses args before the TTY flow); the rev5/rev4
# rdnvm per-page validation (t_fsm_rdnvm.sh drives the real FSM against a fake tconctl register emulator).
# The signal / closed-tty paths have no unit seam in CI (no controlling terminal, no real caffeinate), so
# here we guard that the fix text stays in place — catching a regression that removes it — and the live
# behaviour is checked on the stand (MANUAL_CHECKLIST). Lesson (rev4): a guard does NOT prove a fix works.
. "$TESTDIR/lib.sh"

# ---- bug #1: dashboard honours --dry from the pipe (was ignored — only --lang was read) ----
out=$(env DASH_SELFTEST=1 bash "$SRC/tcon_dash.sh" --dry 2>/dev/null)
assert_contains "bug#1: --dry -> DRY=1"            "$out" "DRY=1"
out=$(env DASH_SELFTEST=1 bash "$SRC/tcon_dash.sh" 2>/dev/null)
assert_contains "bug#1: no --dry -> DRY=0"         "$out" "DRY=0"
out=$(env DASH_SELFTEST=1 DASH_DRY=1 bash "$SRC/tcon_dash.sh" 2>/dev/null)
assert_contains "bug#1: DASH_DRY=1 env -> DRY=1"   "$out" "DRY=1"
out=$(env DASH_SELFTEST=1 bash "$SRC/tcon_dash.sh" --lang ru 2>/dev/null)
assert_contains "bug#1: --lang still parsed"       "$out" "LANG=ru"

# ---- guard: bug #2 (rev3) — during the irreversible write, signals are IGNORED (not killed/orphaned) ----
grep -q "trap '' INT TERM HUP" "$SRC/tcon_flasher_av.sh" && g=yes || g=no
assert_eq "bug#2: engine ignores INT/TERM/HUP during write+burn" "yes" "$g"
grep -q "trap '' INT TERM" "$SRC/tcon_dash.sh" && g=yes || g=no
assert_eq "bug#2: dashboard ignores signals while the engine writes" "yes" "$g"
# ---- guard: rev3 #2 — wrnvm refuses to erase if the sector read/merge failed ----
grep -q 'refusing to erase' "$SRC/tconctl_fsm.sh" && g=yes || g=no
assert_eq "rev3#2: no erase when sector read/merge failed" "yes" "$g"
# ---- guard: rev4 #1 — engine disables tty signal generation (covers caffeinate/run.sh parents) ----
grep -q 'stty -isig' "$SRC/tcon_flasher_av.sh" && g=yes || g=no
assert_eq "rev4#1: engine disables tty signals (stty -isig)" "yes" "$g"
grep -q "trap '' HUP" "$SRC/run.sh" && g=yes || g=no
assert_eq "rev4#1: run.sh survives HUP during the write" "yes" "$g"
# ---- rev5: rdnvm validates EACH page is 256B (a short page FAILS) — covered FUNCTIONALLY in t_fsm_rdnvm.sh
#      (a short page followed by a full one shifted all later data; the rev4 total-length check missed it) ----
grep -q 'short page' "$SRC/tconctl_fsm.sh" && g=yes || g=no
assert_eq "rev5: rdnvm fails per-page on a short page (behaviour in t_fsm_rdnvm.sh)" "yes" "$g"
grep -q 'drop any stale sector' "$SRC/tconctl_fsm.sh" && g=yes || g=no
assert_eq "rev4#3: wrnvm drops a stale sector before reading" "yes" "$g"

# ---- guard: bug #3 — TSS clears stale response + checks curl rc ----
grep -q 'rm -f "$WORK/resp.txt"' "$SRC/tcon_flasher_av.sh" && g=yes || g=no
assert_eq "bug#3: stale resp.txt removed before request" "yes" "$g"
grep -q 'TSS request failed' "$SRC/tcon_flasher_av.sh" && g=yes || g=no
assert_eq "bug#3: TSS curl failure aborts"               "yes" "$g"

# ---- guard: bug #4 — wrnvm propagates FAIL (was: always OK) ----
grep -q 'echo OK || echo FAIL' "$SRC/tconctl_fsm.sh" && g=yes || g=no
assert_eq "bug#4: wrnvm FAIL propagates"          "yes" "$g"

# ---- bug (review-2): --lang with no value must NOT loop (shift 2 on one arg looped forever) ----
out=$(env DASH_SELFTEST=1 bash "$SRC/tcon_dash.sh" --lang 2>/dev/null)
assert_contains "bug: --lang without a value does not loop" "$out" "LANG=en"

# ---- guard: bug #3 — engine runs UN-wrapped (EPID = engine), so the trap's kill actually reaches it ----
grep -q 'not a subshell' "$SRC/tcon_dash.sh" && g=yes || g=no
assert_eq "bug#3: engine runs un-wrapped (EPID = engine)" "yes" "$g"

# ---- guard: rev5 #1 — the dashboard disables tty signal GENERATION for the whole run_engine, covering the
#      prepare phase (engine is a background job that already ignores INT; run.sh/caffeinate above do not —
#      a stray Ctrl-C on prepare would kill them and orphan the engine straight into write+burn) ----
grep -q 'stty -isig </dev/tty' "$SRC/tcon_dash.sh" && g=yes || g=no
assert_eq "rev5#1: dashboard disables tty signals across run_engine" "yes" "$g"
# ---- guard: rev5 #2 — the WAIT loops exit on a dead controlling terminal instead of spinning forever.
#      run.sh's inherited 'trap "" HUP' makes the dashboard HUP trap a no-op (POSIX ignore-on-entry), so a
#      closed window must be detected directly (open(/dev/tty) fails) on the vendor/ready/error/query screens ----
grep -q 'tty_alive' "$SRC/tcon_dash.sh" && g=yes || g=no
assert_eq "rev5#2: wait loops bail out on a closed terminal" "yes" "$g"

# ---- guard: rev6 #1 — the engine aborts BEFORE the point of no return if a controlling terminal that
#      existed at start is gone (window closed during prep: body fetch / TSS). Nothing is written/fused ----
grep -q 'controlling terminal lost during prep' "$SRC/tcon_flasher_av.sh" && g=yes || g=no
assert_eq "rev6#1: engine aborts if the terminal closed during prep" "yes" "$g"
# ---- guard: rev6 #1 — prep fetch cannot hang forever: ipsw_range.pl curl has connect + stall timeouts ----
grep -q 'speed-time' "$SRC/ipsw_range.pl" && g=yes || g=no
assert_eq "rev6#1: ipsw_range curl has a stall timeout (no infinite prep hang)" "yes" "$g"
# ---- guard: rev6 #2 — flashimg FAILs on an empty page WITHIN the image (truncated/removed file), instead
#      of silently skipping it as erased and reporting OK (npages guard keeps a non-4K tail legitimate) ----
grep -q 'empty page @' "$SRC/tconctl_fsm.sh" && g=yes || g=no
assert_eq "rev6#2: flashimg fails on an empty page within the image" "yes" "$g"

# ---- rev7 #1: flashimg refuses a missing/empty/truncated image up front — covered FUNCTIONALLY in
#      t_fsm_flashimg.sh; also guard the page-count sanity that catches a truncated page file ----
grep -q 'page file mismatch' "$SRC/tconctl_fsm.sh" && g=yes || g=no
assert_eq "rev7#1: flashimg guards the page count (truncation; see t_fsm_flashimg.sh)" "yes" "$g"
# ---- guard: rev7 #1 — WORK/scripts are not wiped under a live engine (pidfile checked before cleanup) ----
grep -q 'TCON_ENGINE_PIDFILE' "$SRC/run.sh" && g=yes || g=no
assert_eq "rev7#1: run.sh keeps WORK while the engine pid is alive" "yes" "$g"
grep -q 'TCON_ENGINE_PIDFILE' "$SRC/tcon_flasher_av.sh" && g=yes || g=no
assert_eq "rev7#1: engine records its pid for the cleanup guard" "yes" "$g"
# ---- guard: rev7 #2 — curl --retry removed from ipsw_range (a piped retry duplicates bytes); retry is
#      now in perl with an exact-length check ----
# match the curl ARGUMENT ("--retry"), not the word in the explanatory comment
grep -q '"--retry"' "$SRC/ipsw_range.pl" && g=yes || g=no
assert_eq "rev7#2: curl --retry removed (no piped-retry byte duplication)" "no" "$g"
grep -q 'after 4 attempts' "$SRC/ipsw_range.pl" && g=yes || g=no
assert_eq "rev7#2: ipsw_range retries in perl with a length check" "yes" "$g"
# ---- guard: rev7 #3 — a failure AFTER the first write to the panel warns the operator not to reboot ----
grep -q 'COMMITTED=1' "$SRC/tcon_flasher_av.sh" && g=yes || g=no
assert_eq "rev7#3: engine marks the commit point (first write)" "yes" "$g"
grep -q 'NOREBOOT=1' "$SRC/tcon_dash.sh" && g=yes || g=no
assert_eq "rev7#3: dashboard shows the no-reboot warning after a post-write failure" "yes" "$g"
grep -q '^err.noreboot1' "$SRC/i18n/en" && grep -q '^err.noreboot1' "$SRC/i18n/ru" && g=yes || g=no
assert_eq "rev7#3: no-reboot strings exist in both locales" "yes" "$g"

# ---- guard: rev8 — cleanup waits for a cancelled engine to actually exit before deciding it is alive,
#      so a normal Ctrl-C cancel still wipes WORK instead of leaving it + a false "engine running" warning ----
grep -q 'may still be exiting' "$SRC/run.sh" && g=yes || g=no
assert_eq "rev8: run.sh cleanup waits out a still-exiting engine" "yes" "$g"
