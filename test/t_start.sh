#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# run.sh must tell "tconctl cannot start on this Mac" apart from a panel fault. Driven through
# run.sh --selftest with TCON_VENDOR_FILE pointing at a fake tconctl that dies the way the real one
# does: SIGKILL at launch (macOS policy: not in the trust cache while SIP is enabled), or another
# signal with a dyld "Symbol not found" line (a copy built for a newer macOS). An ordinary exit code,
# even a failing one, means the binary started and must not stop the run.
. "$TESTDIR/lib.sh"

run_with(){ # <kill9|dyld|ok|fail5>
  sandbox_init
  case "$1" in
    kill9) printf '#!/bin/sh\nkill -9 $$\n' >"$SB/tc";;
    dyld)  printf '#!/bin/sh\necho "dyld[123]: Symbol not found: _IOAVDisplayMemoryRead64" >&2\nkill -USR1 $$\n' >"$SB/tc";;
    ok)    printf '#!/bin/sh\necho usage\nexit 0\n' >"$SB/tc";;
    fail5) printf '#!/bin/sh\necho "Fail 5"\nexit 5\n' >"$SB/tc";;
  esac
  chmod +x "$SB/tc"; mkdir -p "$SB/noipsw"
  OUT=$(env FAKE_CODESIGN=apple FAKE_ARCH=arm64 FAKE_POWER='AC Power' FAKE_NET=1 TCON_VENDOR_FILE="$SB/tc" \
        bash "$SRC/run.sh" --selftest --ipsw "$SB/noipsw" 2>&1); RC=$?
  sandbox_done
}

run_with kill9
assert_rc           "tconctl killed at launch: exit 1"                1 "$RC"
assert_contains     "tconctl killed at launch: cause named"           "$OUT" "macOS refused to start"
assert_contains     "tconctl killed at launch: says what to do"       "$OUT" "csrutil disable"
assert_contains     "tconctl killed at launch: not a panel fault"     "$OUT" "not a panel fault"
assert_not_contains "tconctl killed at launch: no selftest report"    "$OUT" "SELFTEST passed"
assert_not_contains "tconctl killed at launch: no shell job notice"   "$OUT" "Killed"

run_with dyld
assert_rc           "tconctl for another macOS: exit 1"               1 "$RC"
assert_contains     "tconctl for another macOS: dyld reason shown"    "$OUT" "Symbol not found: _IOAVDisplayMemoryRead64"
assert_not_contains "tconctl for another macOS: dyld prefix removed"  "$OUT" "dyld[123]"
assert_not_contains "tconctl for another macOS: not blamed on SIP"    "$OUT" "csrutil disable"
assert_not_contains "tconctl for another macOS: no selftest report"   "$OUT" "SELFTEST passed"

run_with ok
assert_rc           "tconctl that starts: exit 0"                     0 "$RC"
assert_contains     "tconctl that starts: selftest passes"            "$OUT" "SELFTEST passed"

run_with fail5
assert_rc           "tconctl that starts but returns an error: exit 0" 0 "$RC"
assert_contains     "tconctl that starts but returns an error: passes" "$OUT" "SELFTEST passed"
