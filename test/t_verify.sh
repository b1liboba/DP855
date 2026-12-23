#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# lib.sh::verify_tconctl — accepts a genuine Apple signature, rejects ad-hoc / invalid / empty / missing.
# Unit test: source the library, drive the codesign fake via FAKE_CODESIGN.
. "$TESTDIR/lib.sh"
sandbox_init
OUT=$( . "$SRC/lib.sh"
  f="$SB/f"; echo binary >"$f"; : >"$SB/empty"
  FAKE_CODESIGN=apple   verify_tconctl "$f";            a=$?
  FAKE_CODESIGN=adhoc   verify_tconctl "$f";            b=$?
  FAKE_CODESIGN=invalid verify_tconctl "$f";            c=$?
  verify_tconctl "$SB/empty";                           d=$?
  verify_tconctl "$SB/does-not-exist";                  e=$?
  printf '%s %s %s %s %s' "$a" "$b" "$c" "$d" "$e" )
sandbox_done
set -- $OUT
assert_rc "verify accepts Apple signature" 0 "${1:-X}"
assert_rc "verify rejects ad-hoc"          1 "${2:-X}"
assert_rc "verify rejects invalid"         1 "${3:-X}"
assert_rc "verify rejects empty file"      1 "${4:-X}"
assert_rc "verify rejects missing file"    1 "${5:-X}"
