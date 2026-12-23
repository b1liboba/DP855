#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# Build & integrity: build.sh produces bundle.tar.gz + index.html with the bundle's real
# SHA-256 pinned in; the bundle contains the expected sources and excludes the third-party
# binary and firmware bodies (they ship via Release / IPSW, never in the tree).
. "$TESTDIR/lib.sh"
out=$(mktemp -d)

sh "$ROOT/build.sh" "$out" >/dev/null 2>&1
assert_rc "build.sh succeeds" 0 "$?"
assert_eq "bundle.tar.gz created" "yes" "$([ -f "$out/bundle.tar.gz" ] && echo yes || echo no)"
assert_eq "index.html created"    "yes" "$([ -f "$out/index.html" ] && echo yes || echo no)"

# pinned SHA must be a real 64-hex (not the placeholder) and equal the bundle's actual hash
pin=$(grep -oE 'BUNDLE_SHA256="[0-9a-f]{64}"' "$out/index.html" | head -1 | sed 's/.*="//;s/"//')
assert_eq "SHA-256 pinned (64 hex)" "64" "${#pin}"
if command -v shasum >/dev/null 2>&1; then real=$(shasum -a 256 "$out/bundle.tar.gz" | awk '{print $1}')
else real=$(sha256sum "$out/bundle.tar.gz" | awk '{print $1}'); fi
assert_eq "pinned SHA matches bundle" "$real" "$pin"

list=$(tar tzf "$out/bundle.tar.gz")
for need in ./run.sh ./tcon_dash.sh ./tconctl_fsm.sh ./tcon_flasher_av.sh ./ui.sh ./lib.sh ./i18n/en ./data/devmap.txt ./data/tconctl.sha256 ./LICENSE ./NOTICE; do
  assert_contains "bundle has $need" "$list" "$need"
done
assert_eq "bundle excludes tconctl binary" 0 "$(printf '%s\n' "$list" | grep -cx './tconctl')"
assert_eq "bundle excludes firmware/"      0 "$(printf '%s\n' "$list" | grep -c '^\./firmware')"
assert_eq "bundle excludes _staging"       0 "$(printf '%s\n' "$list" | grep -c '_staging')"

rm -rf "$out"
