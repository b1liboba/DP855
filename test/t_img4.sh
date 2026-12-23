#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# lib.sh Img4 slicing: img4_payload finds the payload OCTET STRING; to_mountable extracts it.
# Synthetic Img4 is built by the test itself (no private data, no hdiutil): a DER SEQUENCE
# { IA5String "IM4P", OCTET STRING <payload> }.
. "$TESTDIR/lib.sh"
sandbox_init
perl -e 'my $pl="SYNTHETIC-PAYLOAD-DATA";
         my $b=chr(0x16).chr(4)."IM4P".chr(0x04).chr(length($pl)).$pl;
         open F,">",$ARGV[0] or die; binmode F; print F chr(0x30).chr(length($b)).$b;' "$SB/synth.im4p"

OUT=$( . "$SRC/lib.sh"; log(){ :; }; WORK="$SB"
  ol=$(img4_payload "$SB/synth.im4p"); off=${ol%% *}; len=${ol##* }
  sliced=$(tail -c +$((off+1)) "$SB/synth.im4p" | head -c "$len")
  img=$(to_mountable "$SB/synth.im4p"); extracted=$(cat "$img" 2>/dev/null)
  printf '%s|%s|%s' "$len" "$sliced" "$extracted" )
sandbox_done

len=$(printf '%s' "$OUT" | cut -d'|' -f1)
sliced=$(printf '%s' "$OUT" | cut -d'|' -f2)
extracted=$(printf '%s' "$OUT" | cut -d'|' -f3)
assert_eq "img4_payload reports payload length" "22" "$len"
assert_eq "img4_payload offset slices payload"  "SYNTHETIC-PAYLOAD-DATA" "$sliced"
assert_eq "to_mountable extracts payload"        "SYNTHETIC-PAYLOAD-DATA" "$extracted"
