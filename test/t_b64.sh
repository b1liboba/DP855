#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# b64.pl encode/decode (no MIME::Base64 — hand-rolled, so padding is easy to get wrong).
# A fixed vector pins the alphabet/padding; round-trips cover each length residue
# (len%3 == 1/2/0 -> "==" / "=" / no pad); the decoder must also ignore whitespace
# (TSS responses wrap the base64 across lines).
. "$TESTDIR/lib.sh"

enc(){ perl "$SRC/b64.pl" enc "$1"; }
# roundtrip <hex> -> hex (enc then dec, back to hex)
roundtrip(){ perl "$SRC/b64.pl" enc "$1" | perl "$SRC/b64.pl" dec | perl -ne 'print unpack("H*",$_)'; }
# dec_hex <base64> -> hex
dec_hex(){ printf '%s' "$1" | perl "$SRC/b64.pl" dec | perl -ne 'print unpack("H*",$_)'; }

# fixed vector (wrong alphabet or padding would change this)
assert_eq "enc deadbeef = 3q2+7w==" "3q2+7w==" "$(enc deadbeef)"
assert_eq "dec 3q2+7w== = deadbeef" "deadbeef" "$(dec_hex '3q2+7w==')"

# round-trip at each padding residue
assert_eq "roundtrip 1 byte (pad ==)"  "00"     "$(roundtrip 00)"
assert_eq "roundtrip 2 bytes (pad =)"  "0011"   "$(roundtrip 0011)"
assert_eq "roundtrip 3 bytes (no pad)" "001122" "$(roundtrip 001122)"
assert_eq "roundtrip 16 bytes (ECID-sized)" \
  "0123456789abcdeffedcba9876543210" "$(roundtrip 0123456789abcdeffedcba9876543210)"

# decoder tolerates line breaks / whitespace in the base64
nl_out=$(printf '3q2+\n7w==\n' | perl "$SRC/b64.pl" dec | perl -ne 'print unpack("H*",$_)')
assert_eq "dec ignores newlines/whitespace" "deadbeef" "$nl_out"
