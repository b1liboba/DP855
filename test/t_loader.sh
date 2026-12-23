#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# Loader (index.html): downloads the bundle, verifies its pinned SHA-256, unpacks and runs it.
# Must reject on non-macOS, SHA mismatch, or download failure. The bundle is served locally by
# the curl fake (no real network); the unpacked run.sh is driven with --selftest (no flashing).
. "$TESTDIR/lib.sh"

STG=$(mktemp -d); sh "$ROOT/build.sh" "$STG" >/dev/null 2>&1
LOADER="$STG/index.html"; BUNDLE="$STG/bundle.tar.gz"
URL='http://local/DP855/bundle.tar.gz'

# --- success: served bundle matches pin -> unpack -> run.sh --selftest -> exit 0 ---
sandbox_init; vf="$SB/vf"; echo tconctl >"$vf"
OUT=$(env APP_BASE_URL='http://local/DP855' FAKE_SERVE_URL="$URL" FAKE_SERVE_FILE="$BUNDLE" \
  FAKE_OS=Darwin FAKE_ARCH=arm64 FAKE_POWER='AC Power' FAKE_NET=1 FAKE_CODESIGN=apple \
  TCON_VENDOR_FILE="$vf" bash "$LOADER" --selftest 2>&1); RC=$?
sandbox_done
assert_rc       "loader success path exits 0"      0 "$RC"
assert_contains "loader runs the unpacked bundle"  "$OUT" "SELFTEST"

# --- non-macOS: rejected before any download ---
sandbox_init
OUT=$(env APP_BASE_URL='http://local/DP855' FAKE_OS=Linux FAKE_ARCH=arm64 bash "$LOADER" 2>&1); RC=$?
sandbox_done
assert_rc "loader rejects non-macOS (exit 1)" 1 "$RC"

# --- download failure: nothing served -> curl fails -> abort ---
sandbox_init
OUT=$(env APP_BASE_URL='http://local/DP855' FAKE_OS=Darwin FAKE_ARCH=arm64 bash "$LOADER" 2>&1); RC=$?
sandbox_done
assert_rc "loader aborts on download failure (exit 1)" 1 "$RC"

# --- SHA mismatch: serve a corrupted bundle -> refuse ---
bad=$(mktemp); cp "$BUNDLE" "$bad"; printf 'corrupt' >>"$bad"
sandbox_init
OUT=$(env APP_BASE_URL='http://local/DP855' FAKE_SERVE_URL="$URL" FAKE_SERVE_FILE="$bad" \
  FAKE_OS=Darwin FAKE_ARCH=arm64 bash "$LOADER" 2>&1); RC=$?
sandbox_done; rm -f "$bad"
assert_rc "loader refuses SHA mismatch (exit 1)" 1 "$RC"

rm -rf "$STG"
