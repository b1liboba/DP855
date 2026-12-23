#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# lib.sh resolve helpers (the vendor-card core), on the real data tables:
#   revhex (little-endian chip-id -> big-endian), brand_of, vendors_for_xpkg.
# Concrete expected values, so a wrong mapping is caught.
. "$TESTDIR/lib.sh"
OUT=$( . "$SRC/lib.sh"; TCON_DATA="$SRC/data"
  printf '%s|%s|%s|%s' \
    "$(revhex 12810000)" "$(brand_of A41052)" "$(vendors_for_xpkg X3090)" "$(vendors_for_xpkg X1768)" )

assert_eq "revhex little->big endian"     "00008112"       "$(printf '%s' "$OUT" | cut -d'|' -f1)"
assert_eq "brand_of A41052 = LG"          "LG"             "$(printf '%s' "$OUT" | cut -d'|' -f2)"
assert_eq "X3090 offers LG SHARP BOE"     "LG SHARP BOE"   "$(printf '%s' "$OUT" | cut -d'|' -f3)"
assert_eq "X1768 offers SHARP LG (no BOE)" "SHARP LG"      "$(printf '%s' "$OUT" | cut -d'|' -f4)"
