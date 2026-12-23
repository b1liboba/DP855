#!/bin/bash
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# fetch_body.sh — fetch a DP855 firmware body (Firmware/DP855/<Xpkg>/<Xpkg>.bin.plist) from an IPSW.
#   The body = a plist of device_id -> {Payload, Digest(=SHA-256 of Payload), Version}.
#   Modes: --ipsw <unpacked dir> (local, for debugging) | --url <ipsw_url> (Range, production).
#   --verify: check Digest == SHA-256(Payload) for every device_id/component (integrity, NFR4).
# Usage: fetch_body.sh --xpkg X1768 (--ipsw <dir> | --url <ipsw>) --out <file> [--verify]
set -u
SELF="$(cd "$(dirname "$0")" && pwd)"
XPKG=""; IPSW_DIR=""; URL=""; OUT=""; VERIFY=0
while [ $# -gt 0 ]; do case "$1" in
  --xpkg) XPKG="$2"; shift 2;; --ipsw) IPSW_DIR="$2"; shift 2;; --url) URL="$2"; shift 2;;
  --out) OUT="$2"; shift 2;; --verify) VERIFY=1; shift;;
  *) echo "unknown: $1" >&2; exit 2;;
esac; done
[ -n "$XPKG" ] && [ -n "$OUT" ] || { echo "need --xpkg and --out" >&2; exit 2; }
die(){ printf '[FAIL] %s\n' "$*" >&2; exit 1; }
log(){ printf '%s\n' "$*" >&2; }

T="$(mktemp -d "${TMPDIR:-/tmp}/fetchbody.XXXXXX")" || die "mktemp"
trap 'rm -rf "$T"' EXIT INT TERM
sha256(){ if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | awk '{print $1}';
          elif command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'; else echo ""; fi; }

# --- fetch the body (the plist IS Xnnnn.bin) + the manifest carrying the DGST (Xnnnn.bin.plist) ---
REL="Firmware/DP855/$XPKG/$XPKG.bin"            # BODY (plist 1.device_id.*.Payload)
MREL="Firmware/DP855/$XPKG/$XPKG.bin.plist"     # manifest: Baobab,TCON.Digest = DGST for TSS
if [ -n "$IPSW_DIR" ]; then
  src="$IPSW_DIR/$REL"
  [ -f "$src" ] || die "IPSW has no $REL"
  cp "$src" "$OUT" || die "cp body"
  log "body from local IPSW: $REL -> $OUT ($(stat -f%z "$OUT" 2>/dev/null) bytes)"
  if [ -f "$IPSW_DIR/$MREL" ]; then
    DGST="$(plutil -extract 'Baobab,TCON.Digest' raw -o - "$IPSW_DIR/$MREL" 2>/dev/null | tr -d '[:space:]')"
    [ -n "$DGST" ] && { log "DGST(Baobab,TCON)=$DGST"; [ -n "${DGST_OUT:-}" ] && printf '%s' "$DGST" > "$DGST_OUT"; }
  fi
elif [ -n "$URL" ]; then
  [ -f "$SELF/ipsw_range.pl" ] || die "ipsw_range.pl not found for Range mode."
  RD="$T/dl"; mkdir -p "$RD"
  perl "$SELF/ipsw_range.pl" "$URL" "$RD" "Firmware/DP855/$XPKG/" >&2 || die "ipsw_range did not fetch $XPKG."
  [ -f "$RD/$XPKG.bin" ] || die "Range: body $XPKG.bin missing."
  cp "$RD/$XPKG.bin" "$OUT"
  log "body via Range from IPSW: $REL -> $OUT ($(stat -f%z "$OUT" 2>/dev/null) bytes)"
  if [ -f "$RD/$XPKG.bin.plist" ]; then
    DGST="$(plutil -extract 'Baobab,TCON.Digest' raw -o - "$RD/$XPKG.bin.plist" 2>/dev/null | tr -d '[:space:]')"
    [ -n "$DGST" ] && { log "DGST(Baobab,TCON)=$DGST"; [ -n "${DGST_OUT:-}" ] && printf '%s' "$DGST" > "$DGST_OUT"; }
  fi
else
  die "a source is required: --ipsw <dir> or --url <ipsw>."
fi

# --- validity + (optional) Digest check ---
plutil -lint "$OUT" >/dev/null 2>&1 || die "body is not a plist (plutil -lint)."
PROD="$(plutil -extract '1.product_name' raw -o - "$OUT" 2>/dev/null)"; log "product_name=$PROD"
IDS="$(plutil -extract '1.device_id' xml1 -o - "$OUT" 2>/dev/null | grep -oE '<key>[A-Za-z0-9]+</key>' | sed 's/<[^>]*>//g')"
[ -n "$IDS" ] || die "body has no device_id."
log "device_id: $(printf '%s ' $IDS)"

if [ "$VERIFY" = 1 ]; then
  [ -f "$SELF/b64.pl" ] || die "b64.pl not found (needed to decode Payload/Digest)."
  fail=0; checked=0
  for id in $IDS; do
    comps="$(plutil -extract "1.device_id.$id" xml1 -o - "$OUT" 2>/dev/null | grep -oE '<key>[A-Za-z0-9_]+</key>' | sed 's/<[^>]*>//g')"
    for c in $comps; do
      plutil -extract "1.device_id.$id.$c.Payload" raw -o "$T/p.b64" "$OUT" 2>/dev/null || continue
      plutil -extract "1.device_id.$id.$c.Digest"  raw -o "$T/d.b64" "$OUT" 2>/dev/null || continue
      perl "$SELF/b64.pl" dec < "$T/p.b64" > "$T/p.bin"
      got="$(sha256 "$T/p.bin")"
      exp="$(perl "$SELF/b64.pl" dec < "$T/d.b64" | perl -ne 'print unpack("H*",$_)')"
      checked=$((checked+1))
      if [ "$got" = "$exp" ]; then log "  [ok]   $id.$c  SHA256(Payload)==Digest  ($got)"
      else log "  [FAIL] $id.$c  SHA256(Payload)=$got != Digest=$exp"; fail=1; fi
    done
  done
  [ "$checked" -gt 0 ] || die "no Payload+Digest pair found to check."
  [ "$fail" = 0 ] || die "Digest check failed (body corrupt / wrong)."
  log "[OK] Digest check: all $checked component(s) self-consistent."
fi
echo "$OUT"
