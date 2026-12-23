#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# resolve_ipsw + ipsw_catalog.pl: catalog parsing (build-key iteration, highest version, no Restore,
# unknown model) and the resolver's source order (reference vs catalog) + the Apple-HTTPS guard.
# Synthetic catalog is built by the test — no network, no private data. curl is faked.
. "$TESTDIR/lib.sh"

mk_catalog(){ cat >"$1" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>MobileDeviceSoftwareVersionsByVersion</key><dict><key>1</key><dict>
<key>MobileDeviceSoftwareVersions</key><dict>
<key>MacA,1</key><dict><key>20A1</key><dict><key>Restore</key><dict>
<key>FirmwareURL</key><string>https://updates.cdn-apple.com/fake/A.ipsw</string>
<key>ProductVersion</key><string>27.3.1</string></dict></dict></dict>
<key>MacB,2</key><dict>
<key>20B1</key><dict><key>Restore</key><dict>
<key>FirmwareURL</key><string>https://updates.cdn-apple.com/fake/B-old.ipsw</string>
<key>ProductVersion</key><string>27.3</string></dict></dict>
<key>20B2</key><dict><key>Restore</key><dict>
<key>FirmwareURL</key><string>https://updates.cdn-apple.com/fake/B-new.ipsw</string>
<key>ProductVersion</key><string>27.4</string></dict></dict></dict>
<key>MacC,3</key><dict><key>Unknown</key><dict><key>nope</key><string>x</string></dict></dict>
</dict></dict></dict>
</dict></plist>
XML
}

# ---------- A. parser (ipsw_catalog.pl) on the synthetic catalog ----------
sandbox_init
CAT="$SB/cat.xml"; mk_catalog "$CAT"
assert_eq "parser: single build -> its URL" \
  "https://updates.cdn-apple.com/fake/A.ipsw"     "$(perl "$SRC/ipsw_catalog.pl" "$CAT" MacA,1)"
assert_eq "parser: several builds -> highest version" \
  "https://updates.cdn-apple.com/fake/B-new.ipsw" "$(perl "$SRC/ipsw_catalog.pl" "$CAT" MacB,2)"
perl "$SRC/ipsw_catalog.pl" "$CAT" MacC,3 >/dev/null 2>&1
assert_rc "parser: model present but no Restore -> rc1" 1 "$?"
perl "$SRC/ipsw_catalog.pl" "$CAT" MacZ,9 >/dev/null 2>&1
assert_rc "parser: unknown model -> rc1" 1 "$?"
sandbox_done

# ---------- B. is_apple_https guard ----------
OUT=$( . "$SRC/lib.sh"
  is_apple_https "https://mesu.apple.com/x"             && printf A
  is_apple_https "https://updates.cdn-apple.com/x"      && printf B
  is_apple_https "http://mesu.apple.com/x"              || printf c
  is_apple_https "https://evil.com/x"                   || printf d
  is_apple_https "https://evil.com@apple.com.evil.com/" || printf e )
assert_eq "is_apple_https: accept apple, reject http/other/userinfo" "ABcde" "$OUT"

# ---------- C. resolve_ipsw source order (fake curl) ----------
sandbox_init
CAT="$SB/cat.xml"; mk_catalog "$CAT"
REF='https://updates.cdn-apple.com/ref/REFERENCE.ipsw'
# resolve_call <model> <ref_models> <ref_live> <catalog_file> <catalog_down>
resolve_call(){
  env WORK="$SB" IPSW_PARSER="$SRC/ipsw_catalog.pl" \
      TCON_IPSW_REF_URL="$REF" TCON_IPSW_REF_MODELS="$2" \
      TCON_IPSW_CATALOG="https://mesu.apple.com/c.xml" \
      FAKE_REF_LIVE="$3" FAKE_CATALOG_FILE="${4-$CAT}" FAKE_CATALOG_DOWN="${5:-0}" \
      sh -c 'SELF="'"$SRC"'"; . "$SELF/lib.sh"; resolve_ipsw "$1"' _ "$1"
}
assert_eq "resolve: covered model + ref live -> reference URL" \
  "$REF" "$(resolve_call 'MacA,1' 'MacA,1 MacB,2' 1)"
assert_eq "resolve: covered model + ref DOWN -> catalog" \
  "https://updates.cdn-apple.com/fake/A.ipsw" "$(resolve_call 'MacA,1' 'MacA,1 MacB,2' 0)"
assert_eq "resolve: model NOT covered -> catalog (even if ref live)" \
  "https://updates.cdn-apple.com/fake/B-new.ipsw" "$(resolve_call 'MacB,2' 'MacA,1' 1)"
resolve_call 'MacZ,9' 'MacA,1' 1 >/dev/null 2>&1
assert_rc "resolve: unknown model (not covered, not in catalog) -> rc1" 1 "$?"
resolve_call 'MacB,2' 'MacA,1' 1 '' 1 >/dev/null 2>&1
assert_rc "resolve: catalog unreachable -> rc1" 1 "$?"

# explicit operator override (TCON_IPSW_URL) wins verbatim, any model, without touching the catalog
OV='https://updates.cdn-apple.com/custom/OVERRIDE.ipsw'
OUT=$(env WORK="$SB" IPSW_PARSER="$SRC/ipsw_catalog.pl" TCON_IPSW_URL="$OV" \
        TCON_IPSW_REF_MODELS='MacA,1' FAKE_REF_LIVE=0 FAKE_CATALOG_DOWN=1 \
        TCON_IPSW_CATALOG='https://mesu.apple.com/c.xml' \
        sh -c 'SELF="'"$SRC"'"; . "$SELF/lib.sh"; resolve_ipsw "$1"' _ 'MacZ,9')
assert_eq "resolve: TCON_IPSW_URL override wins (any model, no catalog)" "$OV" "$OUT"
env TCON_IPSW_URL='https://evil.com/x.ipsw' \
    sh -c 'SELF="'"$SRC"'"; . "$SELF/lib.sh"; resolve_ipsw MacA,1' >/dev/null 2>&1
assert_rc "resolve: non-Apple override refused -> rc1" 1 "$?"

# ipsw_url_for_this_mac: model comes from sysctl (faked) -> reference when covered & live
OUT=$(env WORK="$SB" IPSW_PARSER="$SRC/ipsw_catalog.pl" TCON_IPSW_REF_URL="$REF" \
        TCON_IPSW_REF_MODELS='Mac14,7' FAKE_MODEL='Mac14,7' FAKE_REF_LIVE=1 \
        sh -c 'SELF="'"$SRC"'"; . "$SELF/lib.sh"; ipsw_url_for_this_mac')
assert_eq "ipsw_url_for_this_mac: sysctl model -> reference URL" "$REF" "$OUT"
sandbox_done
