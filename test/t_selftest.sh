#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# tconctl resolution + preflight gates, driven through the engine's self-check entry point
# (run.sh --selftest): preflight runs, tconctl is resolved and signature-checked, NOTHING is
# flashed. Uses fakes for arch / power / network / codesign. Asserts on stable tokens
# (flag/var names, exit codes, "SELFTEST"), not on translatable prose.
. "$TESTDIR/lib.sh"

run_selftest(){ # <extra FAKE_* assignments...>
  sandbox_init
  vf="$SB/vendorfile"; echo 'fake-tconctl-binary' >"$vf"  # non-empty (verify checks [ -s ]); codesign fake decides validity
  OUT=$(env "$@" TCON_VENDOR_FILE="$vf" bash "$SRC/run.sh" --selftest 2>&1); RC=$?
  sandbox_done
}

# --- success: Apple-signed vendor file via env -> preflight passes, selftest report, exit 0 ---
run_selftest FAKE_CODESIGN=apple FAKE_ARCH=arm64 FAKE_POWER='AC Power' FAKE_NET=1
assert_rc       "selftest success exits 0"             0 "$RC"
assert_contains "selftest reaches its report"          "$OUT" "SELFTEST"
assert_contains "tconctl taken from TCON_VENDOR_FILE"  "$OUT" "TCON_VENDOR_FILE"

# --- ad-hoc signature must be rejected by the codesign gate: env source not accepted, no other
#     source available -> dies before the selftest report, exit 1 ---
run_selftest FAKE_CODESIGN=adhoc FAKE_ARCH=arm64 FAKE_POWER='AC Power' FAKE_NET=1
assert_rc           "ad-hoc tconctl rejected (exit 1)"  1 "$RC"
assert_not_contains "ad-hoc never reaches report"       "$OUT" "SELFTEST"

# --- non-arm64 host -> hard stop, exit 1, nothing resolved ---
run_selftest FAKE_CODESIGN=apple FAKE_ARCH=x86_64 FAKE_POWER='AC Power' FAKE_NET=1
assert_rc "non-arm64 host rejected (exit 1)" 1 "$RC"

# --- source: cache (no env), Apple-signed -> accepted, exit 0 ---
sandbox_init
mkdir -p "$HOME/Library/Caches/tcon-flasher"; echo tconctl >"$HOME/Library/Caches/tcon-flasher/tconctl"
OUT=$(env FAKE_CODESIGN=apple FAKE_ARCH=arm64 FAKE_POWER='AC Power' FAKE_NET=1 bash "$SRC/run.sh" --selftest 2>&1); RC=$?
sandbox_done
assert_rc       "cache source exits 0"  0 "$RC"
assert_contains "cache reaches report"  "$OUT" "SELFTEST"

# --- corrupt cache (bad signature) rejected; no other source -> exit 1 ---
sandbox_init
mkdir -p "$HOME/Library/Caches/tcon-flasher"; echo bad >"$HOME/Library/Caches/tcon-flasher/tconctl"
OUT=$(env FAKE_CODESIGN=invalid FAKE_ARCH=arm64 FAKE_POWER='AC Power' FAKE_NET=1 bash "$SRC/run.sh" --selftest 2>&1); RC=$?
sandbox_done
assert_rc "corrupt cache rejected (exit 1)" 1 "$RC"
