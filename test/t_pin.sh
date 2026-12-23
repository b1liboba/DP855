#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# The tconctl published next to the loader is pinned by SHA-256 (data/tconctl.sha256, inside the
# bundle). Driven through run.sh --selftest on a copy of src/ with its own pin, so nothing here
# depends on the real binary: a download with the pinned hash is accepted, any other is ignored
# (resolution falls through to the extract fallback, which has no source here -> exit 1), and an
# empty pin means "no pin". Also: build.sh refuses a pages/tconctl that does not match the pin.
. "$TESTDIR/lib.sh"

hash_of(){ if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | awk '{print $1}'; else sha256sum "$1" | awk '{print $1}'; fi; }

run_release(){ # <pin: match|other|empty>
  sandbox_init
  cp -R "$SRC" "$SB/src"; rm -rf "$SB/src/logs"
  echo 'fake-hosted-tconctl' >"$SB/served"
  case "$1" in
    match) hash_of "$SB/served" >"$SB/src/data/tconctl.sha256";;
    other) echo 0000000000000000000000000000000000000000000000000000000000000000 >"$SB/src/data/tconctl.sha256";;
    empty) : >"$SB/src/data/tconctl.sha256";;
  esac
  mkdir -p "$SB/noipsw"
  OUT=$(env FAKE_CODESIGN=apple FAKE_ARCH=arm64 FAKE_POWER='AC Power' FAKE_NET=1 \
        APP_BASE_URL=http://pages.test FAKE_SERVE_URL=http://pages.test/tconctl FAKE_SERVE_FILE="$SB/served" \
        bash "$SB/src/run.sh" --selftest --ipsw "$SB/noipsw" 2>&1); RC=$?
  CACHED=$([ -e "$HOME/Library/Caches/tcon-flasher/tconctl" ] && echo yes || echo no)
  sandbox_done
}

run_release match
assert_rc           "hosted tconctl with the pinned hash: exit 0"   0 "$RC"
assert_contains     "hosted tconctl with the pinned hash: used"     "$OUT" "source: release"
assert_eq           "no-install run leaves no tconctl in the cache"  "no" "$CACHED"

run_release other
assert_rc           "hosted tconctl with another hash: exit 1"      1 "$RC"
assert_contains     "hosted tconctl with another hash: named"       "$OUT" "tconctl.sha256"
assert_not_contains "hosted tconctl with another hash: not used"    "$OUT" "source: release"
assert_not_contains "hosted tconctl with another hash: no report"   "$OUT" "SELFTEST"

run_release empty
assert_rc           "empty pin means no pin: exit 0"                0 "$RC"
assert_contains     "empty pin means no pin: used"                  "$OUT" "source: release"

# --- build.sh: the published binary must be the pinned one ---
if [ -f "$ROOT/pages/tconctl" ]; then
  out=$(mktemp -d)
  sh "$ROOT/build.sh" "$out" >/dev/null 2>&1
  assert_eq "build publishes tconctl next to the loader" "yes" "$([ -f "$out/tconctl" ] && echo yes || echo no)"
  assert_eq "published tconctl has the pinned hash" "$(tr -d ' \r\n' <"$ROOT/src/data/tconctl.sha256")" "$(hash_of "$out/tconctl")"
  rm -rf "$out"
  # a copy of the tree with a wrong pin: the build must stop and publish nothing
  cp=$(mktemp -d); out=$(mktemp -d)
  cp -R "$ROOT/src" "$ROOT/pages" "$ROOT/build.sh" "$ROOT/index.html" "$ROOT/LICENSE" "$ROOT/NOTICE" "$cp/"; rm -rf "$cp/src/logs"
  echo 0000000000000000000000000000000000000000000000000000000000000000 >"$cp/src/data/tconctl.sha256"
  sh "$cp/build.sh" "$out" >/dev/null 2>&1
  assert_rc "build stops when the pin does not match" 1 "$?"
  assert_eq "nothing is published on a pin mismatch" "0" "$(ls "$out" | wc -l | tr -d ' ')"
  rm -rf "$cp" "$out"
else
  test_skip "build publishes tconctl next to the loader" "no pages/tconctl in this tree"
fi
