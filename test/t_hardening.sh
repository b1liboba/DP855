#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# Hardening from the independent code review (security/robustness beyond burn-safety #1-4,#6):
# loader SHA fail-closed, verify_tconctl fail-closed, verified fallback tconctl, no curl -k on TSS,
# no stale cached body, src/logs never shipped. Loader check is functional; the rest are guards
# (the code paths have no unit seam — behavioural checks live in MANUAL_CHECKLIST).
. "$TESTDIR/lib.sh"

# ---- functional: a raw/un-stamped index.html (placeholder SHA) must REFUSE (was: skip with a warning) ----
STG=$(mktemp -d); sh "$ROOT/build.sh" "$STG/stg" >/dev/null 2>&1   # a real bundle to serve
sandbox_init
out=$(env APP_BASE_URL='http://local/DP855' FAKE_SERVE_URL='http://local/DP855/bundle.tar.gz' \
      FAKE_SERVE_FILE="$STG/stg/bundle.tar.gz" FAKE_OS=Darwin FAKE_ARCH=arm64 \
      bash "$ROOT/index.html" 2>&1); rc=$?
sandbox_done; rm -rf "$STG"
assert_rc       "hardening: raw index (placeholder SHA) refuses"  1 "$rc"
assert_contains "hardening: loader says SHA not stamped"          "$out" "not stamped"

# ---- guards (no unit seam) ----
grep -q 'TCON_ALLOW_UNVERIFIED' "$SRC/lib.sh" && g=yes || g=no
assert_eq "hardening: verify_tconctl fail-closed without codesign"      "yes"  "$g"
grep -q 'verify_tconctl "$TCPATH"' "$SRC/tcon_flasher_av.sh" && g=yes || g=no
assert_eq "hardening: fallback tconctl verified before running as root" "yes"  "$g"
grep -q 'curl -k' "$SRC/tcon_flasher_av.sh" && g=FOUND || g=gone
assert_eq "hardening: curl -k removed from the TSS request"             "gone" "$g"
grep -q 'always re-fetch' "$SRC/tcon_flasher_av.sh" && g=yes || g=no
assert_eq "hardening: body re-fetched+re-verified (no stale cache)"     "yes"  "$g"
grep -q 'never ship src/logs' "$ROOT/build.sh" && g=yes || g=no
assert_eq "hardening: build.sh excludes src/logs from the bundle"       "yes"  "$g"
grep -q 'see the log' "$SRC/tcon_flasher_av.sh" && g=FOUND || g=gone
assert_eq "interface: no pointer to a log that is wiped on exit"         "gone" "$g"
grep -q 't err.tail' "$SRC/tcon_dash.sh" && g=yes || g=no
assert_eq "interface: a failed run prints the engine's last lines"        "yes"  "$g"
grep -q 'PANEL_V=$(t val.fused); PANEL_C="$GRN"' "$SRC/tcon_dash.sh" && g=yes || g=no
assert_eq "interface: READY shows the panel as fused, not virgin"        "yes"  "$g"
