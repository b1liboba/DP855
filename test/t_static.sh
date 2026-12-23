#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# Static analysis: every shell script parses, every perl script compiles, and no bundle
# script carries CRLF line endings (which break /bin/sh in recoveryOS).
. "$TESTDIR/lib.sh"

for f in "$SRC/run.sh" "$SRC/ui.sh" "$SRC/tcon_dash.sh" "$SRC/tcon_flasher_av.sh" \
         "$SRC/tconctl_fsm.sh" "$SRC/extract_tconctl.sh" "$SRC/fetch_body.sh" "$ROOT/build.sh"; do
  bash -n "$f" 2>/dev/null
  assert_rc "parse: $(basename "$f")" 0 "$?"
done

for f in "$SRC/b64.pl" "$SRC/ipsw_range.pl"; do
  perl -c "$f" >/dev/null 2>&1
  assert_rc "compile: $(basename "$f")" 0 "$?"
done

crlf=""
for f in "$SRC"/*.sh "$SRC"/*.pl "$ROOT/build.sh"; do
  perl -ne 'BEGIN{$h=0} $h=1 if /\r/; END{exit $h}' "$f" || crlf="$crlf $(basename "$f")"
done
assert_eq "no CRLF in bundle scripts" "" "$crlf"

# i18n: no dead keys (referenced in neither tcon_dash.sh nor ui.sh) — keeps the catalog from rotting (rev9)
unused=""
for k in $(cut -f1 "$SRC/i18n/en"); do
  [ "$k" = _name ] && continue
  ke=$(printf '%s' "$k" | sed 's/[.]/\\./g')   # word-boundary: 'rn.title' must NOT match inside 'warn.title'
  grep -qE "(^|[^A-Za-z0-9_.])$ke([^A-Za-z0-9_.]|$)" "$SRC/tcon_dash.sh" "$SRC/ui.sh" || unused="$unused $k"
done
assert_eq "i18n: no unused keys" "" "$unused"

# i18n: every rendered line fits the 72-column full-screen frame (BW=72); \n splits a multi-line value (rev9)
long=$(perl -CSD -F'\t' -lane 'next unless defined $F[1]; for my $l (split /\\n/, $F[1]){ print "$ARGV:$F[0]" if length($l) > 72 }' "$SRC"/i18n/en "$SRC"/i18n/ru)
assert_eq "i18n: every line fits the 72-column frame" "" "$long"

# rev17: the bundle must run on a clean Mac. These commands exist in /usr/bin only as stubs until the
# command line developer tools are installed: calling one pops up an "install the tools" dialog (seen in
# the field for `strings`, in the middle of a write) and returns nothing. Only a command position counts
# (line start, or after | ; & ( ` then do else); comment lines and calls guarded by `xcode-select -p` do not.
stubs=$(perl -ne '
  next if /^\s*#/ or /xcode-select -p/;
  print "$ARGV:$.\n" if /(?:^|[|;&(`]|\bthen|\bdo|\belse)\s*(?:strings|nm|otool|lipo|vtool|objdump|python3?|xcrun|git|make|clang|gcc|cc|strip|install_name_tool|dsymutil|lldb|swift)\s+\S/;
  close ARGV if eof;' "$SRC"/*.sh "$ROOT/index.html" | sed 's|.*/||' | tr '\n' ' ')
assert_eq "no developer-tool commands in the bundle" "" "$stubs"
