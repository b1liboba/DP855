#!/bin/bash
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# extract_tconctl.sh — fallback extraction of the pristine Apple `tconctl` from a mac IPSW/ramdisk.
#   Needed for the no-AMFI path (tconctl_fsm.sh): a tconctl with a REAL Apple signature + the
#   ioavfamily entitlement => AMFI admits it WITHOUT AMFI-off. Do NOT re-sign it (that kills the
#   signature => Killed:9).
#
# Used when no ready tconctl is in the bundle/cache (resolution order: bundle -> cache -> extract).
# All tools are stock on a clean Mac: perl, tail, head, od, hdiutil, codesign, cp. No img4/lzfse/python3.
#
# Proven on a stock Mac (2026-12-19): the RestoreRamDisk component = Img4 (short DER) + RAW APFS (not
# compressed at the Img4 level) -> strip the wrapper = TLV parse (first OCTET STRING) -> hdiutil attach
# read-only -> cp usr/local/bin/tconctl -> codesign -v.
#
# Usage:
#   extract_tconctl.sh --ramdisk <dmg>            # a ramdisk component directly (Img4 or UDRW/UDZO)
#   extract_tconctl.sh --ipsw <unpacked_dir>      # an IPSW directory: scan the root *.dmg (except *.aea)
#   extract_tconctl.sh --url <ipsw_url>           # fetch the ramdisk component via HTTP Range
#   [--out <path>]   where to place it (default ~/Library/Caches/tcon-flasher/tconctl)
#   [--force]        re-extract even if --out is already valid
set -u

OUT="${XDG_CACHE_HOME:-$HOME/Library/Caches}/tcon-flasher/tconctl"
SRC_RD=""; SRC_IPSW=""; SRC_URL=""; FORCE=0
while [ $# -gt 0 ]; do case "$1" in
  --ramdisk) SRC_RD="$2"; shift 2;;
  --ipsw)    SRC_IPSW="$2"; shift 2;;
  --url)     SRC_URL="$2"; shift 2;;
  --out)     OUT="$2"; shift 2;;
  --force)   FORCE=1; shift;;
  -h|--help) sed -n '2,24p' "$0"; exit 0;;
  *) echo "unknown argument: $1" >&2; exit 2;;
esac; done

die(){ printf '[FAIL] %s\n' "$*" >&2; exit 1; }
log(){ printf '%s\n' "$*" >&2; }
SELF="$(cd "$(dirname "$0")" && pwd)"
. "$SELF/lib.sh"            # shared helpers (verify_tconctl, img4_payload, to_mountable)

WORK="$(mktemp -d "${TMPDIR:-/tmp}/extract_tconctl.XXXXXX")" || die "mktemp"
MP=""; trap '[ -n "$MP" ] && hdiutil detach "$MP" >/dev/null 2>&1; rm -rf "$WORK"' EXIT INT TERM

# verify_tconctl(), img4_payload(), to_mountable() are provided by lib.sh (sourced above).

# --- mount an image and grab tconctl if it is there ---
grab_from(){ # $1=component -> 0 if tconctl was extracted into $OUT
  local comp="$1" img
  img="$(to_mountable "$comp")" || return 1
  [ -n "$img" ] || return 1
  MP="$WORK/mp"; mkdir -p "$MP"
  hdiutil attach -readonly -nobrowse -owners off -mountpoint "$MP" "$img" >/dev/null 2>&1 \
    || { log "  [skip] cannot mount $(basename "$comp")"; MP=""; return 1; }
  local tc="$MP/usr/local/bin/tconctl"
  if [ -f "$tc" ]; then
    mkdir -p "$(dirname "$OUT")"
    cp "$tc" "$OUT" && chmod +x "$OUT"
    hdiutil detach "$MP" >/dev/null 2>&1; MP=""
    [ -f "$WORK/payload.dmg" ] && rm -f "$WORK/payload.dmg"
    if verify_tconctl "$OUT"; then
      log "  [OK] tconctl extracted: $OUT ($(stat -f%z "$OUT" 2>/dev/null) bytes, md5=$( (md5 -q "$OUT" 2>/dev/null) || echo '?'))"
      return 0
    else
      log "  [FAIL] extracted but signature invalid — removing"; rm -f "$OUT"; return 1
    fi
  fi
  hdiutil detach "$MP" >/dev/null 2>&1; MP=""
  [ -f "$WORK/payload.dmg" ] && rm -f "$WORK/payload.dmg"
  return 1
}

# ---------------- main ----------------
if [ -f "$OUT" ] && [ "$FORCE" != 1 ] && verify_tconctl "$OUT"; then
  log "tconctl already cached and valid: $OUT (use --force to re-extract)"; exit 0
fi

# --url: Range-download a ramdisk component from the public IPSW, then grab_from (scan candidates)
if [ -n "$SRC_URL" ]; then
  [ -f "$SELF/ipsw_range.pl" ] || die "ipsw_range.pl not found next to this script (needed for --url)."
  log "listing ramdisk candidates in the IPSW (Range CD)…"
  LST="$(perl "$SELF/ipsw_range.pl" --list "$SRC_URL" '[0-9][0-9][0-9]-[0-9]+-[0-9]+\.dmg$' 2>/dev/null)"
  URLCANDS="$(printf '%s\n' "$LST" | awk -F'\t' '$4>=8388608 && $4<=471859200 {print $1}')"
  [ -n "$URLCANDS" ] || die "no ramdisk candidates found in the IPSW (NNN-*.dmg 8–450 MB)."
  for name in $URLCANDS; do
    base="$(basename "$name")"
    mb="$(printf '%s\n' "$LST" | awk -F'\t' -v n="$name" '$1==n{printf "%d", $4/1048576}')"
    log "--- candidate $base (~${mb} MB) — Range download ---"
    rm -rf "$WORK/rd"; mkdir -p "$WORK/rd"
    esc="$(printf '%s' "$name" | sed 's/[.[*^$]/\\&/g')"
    perl "$SELF/ipsw_range.pl" "$SRC_URL" "$WORK/rd" "${esc}\$" >&2 || { log "[skip] cannot download $base"; continue; }
    [ -f "$WORK/rd/$base" ] || { log "[skip] $base missing after download"; continue; }
    if grab_from "$WORK/rd/$base"; then rm -rf "$WORK/rd"; exit 0; fi
    rm -rf "$WORK/rd"
  done
  die "tconctl not found in any ramdisk candidate (--url)."
fi

CANDS=""
if [ -n "$SRC_RD" ]; then
  [ -f "$SRC_RD" ] || die "no ramdisk file: $SRC_RD"
  CANDS="$SRC_RD"
elif [ -n "$SRC_IPSW" ]; then
  if [ -d "$SRC_IPSW" ]; then
    # root *.dmg (except *.aea = encrypted rootfs), 8 MB..450 MB — ramdisk candidates
    for f in "$SRC_IPSW"/*.dmg; do
      [ -f "$f" ] || continue; case "$f" in *.aea) continue;; esac
      sz=$(stat -f%z "$f" 2>/dev/null || echo 0)
      [ "$sz" -ge 8388608 ] && [ "$sz" -le 471859200 ] && CANDS="$CANDS $f"
    done
    [ -n "$CANDS" ] || die "no ramdisk candidates in the IPSW directory (*.dmg 8–450 MB)."
  else
    die "zip/.ipsw not supported yet. Pass an unpacked directory --ipsw <dir> or --ramdisk <dmg>."
  fi
else
  die "a source is required: --ramdisk <dmg>, --ipsw <unpacked dir>, or --url <ipsw_url>."
fi

log "ramdisk candidates:"; for c in $CANDS; do log "  - $(basename "$c") ($(stat -f%z "$c" 2>/dev/null) bytes)"; done
for c in $CANDS; do
  log "--- trying $(basename "$c") ---"
  grab_from "$c" && exit 0
done
die "tconctl not found in any candidate."
