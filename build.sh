#!/bin/bash
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# build.sh — build the public DP855 flasher distribution.
#   Produces bundle.tar.gz from src/ and pins its SHA-256 into index.html (integrity pin).
#   Output (default ./_staging/): index.html + bundle.tar.gz + tconctl — the GitHub Pages root.
#
#   tconctl (the third-party Apple binary) is kept in pages/tconctl and published next to index.html.
#   Its SHA-256 is pinned in src/data/tconctl.sha256, which travels inside the bundle: the build stops
#   if the two differ, and src/run.sh ignores a downloaded tconctl with another hash. src/run.sh fetches
#   it from $APP_BASE_URL/tconctl; if it is not there, it falls back to extracting from a public IPSW
#   (src/extract_tconctl.sh). Bodies: IPSW (Range) too.
#
# usage: ./build.sh [<out-dir>]
set -eu
SELF="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-$SELF/_staging}"; case "$OUT" in /*) ;; *) OUT="$PWD/$OUT";; esac   # absolutise: tar runs after 'cd "$OUT/bundle"' and needs an absolute path
command -v shasum >/dev/null 2>&1 || command -v sha256sum >/dev/null 2>&1 || { echo "need shasum or sha256sum" >&2; exit 1; }
[ -f "$SELF/src/run.sh" ] || { echo "no src/run.sh — run from the repository root" >&2; exit 1; }
sha256f(){ if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | awk '{print $1}'; else sha256sum "$1" | awk '{print $1}'; fi; }

# the published tconctl must be exactly the pinned one (change the binary and the pin in one commit)
TCSRC="$SELF/pages/tconctl"; PINF="$SELF/src/data/tconctl.sha256"
if [ -f "$TCSRC" ]; then
  PIN=""; [ -f "$PINF" ] && PIN="$(tr -d ' \r\n' < "$PINF")"
  TCSHA="$(sha256f "$TCSRC")"
  [ "$PIN" = "$TCSHA" ] || { echo "pages/tconctl ($TCSHA) does not match the pin in src/data/tconctl.sha256 (${PIN:-empty}) — update both together" >&2; exit 1; }
fi

mkdir -p "$OUT" || { echo "cannot create out dir $OUT" >&2; exit 1; }
rm -rf "$OUT/bundle" "$OUT/bundle.tar.gz" "$OUT/index.html" "$OUT/tconctl"   # only our artifacts, never the whole $OUT
mkdir -p "$OUT/bundle"
cp -R "$SELF/src/." "$OUT/bundle/"
cp "$SELF/LICENSE" "$SELF/NOTICE" "$OUT/bundle/"   # GPL: the licence + notice travel with every copy
rm -rf "$OUT/bundle/logs"   # never ship src/logs (test-Mac data) into the public bundle
# normalize line endings (in case of CRLF from a Windows editor): bundle scripts must be LF
for f in "$OUT"/bundle/*.sh "$OUT"/bundle/*.pl; do [ -f "$f" ] && perl -i -pe 's/\r\n/\n/g' "$f"; done

( cd "$OUT/bundle" && tar czf "$OUT/bundle.tar.gz" . )
SHA="$(sha256f "$OUT/bundle.tar.gz")"
sed "s|^  BUNDLE_SHA256=.*|  BUNDLE_SHA256=\"$SHA\"|" "$SELF/index.html" > "$OUT/index.html"
rm -rf "$OUT/bundle"
TCMSG="no pages/tconctl — clients will extract it from a public IPSW"
if [ -f "$TCSRC" ]; then cp "$TCSRC" "$OUT/tconctl"; TCMSG="$OUT/tconctl (SHA-256=$TCSHA)"; fi

echo "DONE: $OUT/bundle.tar.gz + $OUT/index.html  (SHA-256=$SHA)"
echo "tconctl: $TCMSG"
echo "The whole of $OUT is the GitHub Pages root (tconctl is served as \$APP_BASE_URL/tconctl)."
