# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# test/lib.sh — shared helpers, sourced by every test/t_*.sh.
# Provides: repo paths, a fake-environment sandbox (PATH override), and TAP-style
# assertions. Assertions PRINT a result line and never exit, so one failing check
# does not abort the rest of a test file. The runner (run.sh) aggregates the lines.
: "${TESTDIR:?source test files via 'sh test/run.sh' (sets TESTDIR)}"
ROOT=$(cd "$TESTDIR/.." && pwd)
SRC="$ROOT/src"

# --- sandbox: isolated temp dir, fake system tools shadowing real ones on PATH ---
# Call sandbox_init at the top of a test that drives code touching hardware/system
# (ioreg/pmset/sysctl/sw_vers/curl/codesign/tconctl). Fakes log their invocation to
# $FAKE_LOG and emit values configurable via FAKE_* env vars (see test/fakes/*).
sandbox_init(){
  SB=$(mktemp -d)
  for f in "$TESTDIR"/fakes/*; do
    [ -f "$f" ] || continue
    cp "$f" "$SB/$(basename "$f")"; chmod +x "$SB/$(basename "$f")"
  done
  PATH="$SB:$PATH"; export PATH
  HOME="$SB/home"; mkdir -p "$HOME"; export HOME
  TCONCTL="$SB/tconctl"; export TCONCTL
  FAKE_LOG="$SB/calls.log"; export FAKE_LOG; : >"$FAKE_LOG"
}
sandbox_done(){ [ -n "${SB:-}" ] && rm -rf "$SB"; SB=""; }

# --- TAP-style assertions ---
# assert_eq <desc> <expected> <actual>
assert_eq(){
  if [ "$2" = "$3" ]; then printf 'ok - %s\n' "$1"
  else printf 'not ok - %s\n#     expected: [%s]\n#     actual:   [%s]\n' "$1" "$2" "$3"; fi
}
# assert_rc <desc> <expected_rc> <actual_rc>
assert_rc(){
  if [ "$2" = "$3" ]; then printf 'ok - %s\n' "$1"
  else printf 'not ok - %s (expected rc %s, got %s)\n' "$1" "$2" "$3"; fi
}
# assert_contains <desc> <haystack> <needle>
assert_contains(){
  case "$2" in *"$3"*) printf 'ok - %s\n' "$1";; *) printf 'not ok - %s (missing: %s)\n' "$1" "$3";; esac
}
# assert_not_contains <desc> <haystack> <needle>
assert_not_contains(){
  case "$2" in *"$3"*) printf 'not ok - %s (unexpected: %s)\n' "$1" "$3";; *) printf 'ok - %s\n' "$1";; esac
}
# test_skip <desc> <reason> — a check that cannot run in this environment.
test_skip(){ printf 'skip - %s # %s\n' "$1" "$2"; }
