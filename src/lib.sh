# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# lib.sh — shared, side-effect-free helpers sourced by run.sh and extract_tconctl.sh.
# Keeping this logic in one place means it is tested once and reused, not duplicated.
# POSIX sh (no 'local'); callers set TCON_DATA (for brand_of) and WORK (for to_mountable) as needed.

# verify_tconctl <path> -> 0 if the file is a genuine Apple-signed (non-ad-hoc) com.apple.tconctl.
# codesign is present in macOS and recoveryOS (HW-verified); if ever absent we FAIL CLOSED (refuse)
# unless TCON_ALLOW_UNVERIFIED=1 — never run an unverified binary as root.
verify_tconctl(){
  _f="$1"; [ -s "$_f" ] || return 1
  if ! command -v codesign >/dev/null 2>&1; then          # was fail-OPEN (return 0); now fail-CLOSED
    [ "${TCON_ALLOW_UNVERIFIED:-0}" = 1 ] && return 0
    echo "verify_tconctl: no codesign to check the Apple signature — refusing (TCON_ALLOW_UNVERIFIED=1 to override)" >&2
    return 1
  fi
  codesign -v "$_f" >/dev/null 2>&1 || return 1
  _info=$(codesign -dvvv "$_f" 2>&1)
  printf '%s' "$_info" | grep -q 'Identifier=com.apple.tconctl' || return 1
  printf '%s' "$_info" | grep -qi 'flags=.*adhoc' && return 1
  return 0
}

# revhex <hex> -> byte-reverse the first 4 bytes (8 hex chars): little-endian <...> -> big-endian.
revhex(){ perl -e 'my $s=substr($ARGV[0],0,8); print join("",reverse($s=~/../g));' "$1"; }

# brand_of <device-id> -> vendor (LG/SHARP/BOE), uppercased, from $TCON_DATA/devbrand.txt.
brand_of(){ awk -v d="$1" '$1==d{print toupper($3);exit}' "$TCON_DATA/devbrand.txt" 2>/dev/null; }

# vendors_for_xpkg <Xpkg> -> space-separated, de-duplicated vendor list available for that X-package
# (the brands of the device-ids mapped to it in $TCON_DATA/devmap.txt). This is what the operator
# card offers. E.g. X3090 -> "LG SHARP BOE", X1768 -> "SHARP LG".
vendors_for_xpkg(){
  _vl=""
  for _d in $(awk -v x="$1" '$2==x{print $1}' "$TCON_DATA/devmap.txt"); do
    _b=$(brand_of "$_d"); [ -n "$_b" ] || continue
    case " $_vl " in *" $_b "*) ;; *) _vl="$_vl $_b";; esac
  done
  printf '%s' "${_vl# }"
}

# img4_payload <file> -> "<offset> <len>" of the first OCTET STRING (payload) in an Img4/IM4P
# DER wrapper, or empty on failure. Reads only the header (first 512 bytes).
img4_payload(){
  perl -e '
    my $f=$ARGV[0]; open my $h,"<",$f or die "open:$!"; binmode $h;
    my $buf=""; read($h,$buf,512); close $h;
    my $p=0; my $n=length($buf);
    sub tl { my $t=ord(substr($buf,$p,1)); $p++;
             my $l=ord(substr($buf,$p,1)); $p++;
             if($l & 0x80){ my $k=$l&0x7f; $l=0; for(1..$k){ $l=($l<<8)|ord(substr($buf,$p,1)); $p++; } }
             return ($t,$l); }
    my ($t,$l)=tl(); exit 1 unless $t==0x30;        # top-level SEQUENCE
    while($p < $n-6){
      my ($tt,$ll)=tl();                             # element: $p now at its content
      if($tt==0x04){ print "$p $ll\n"; exit 0; }     # first OCTET STRING = payload
      $p += $ll;                                     # skip (IM4P type/desc strings are short)
    }
    exit 1;
  ' "$1" 2>/dev/null
}

# to_mountable <component> -> prints a path to a mountable image: strips the Img4 wrapper if present
# (DER magic 0x30), rejecting a compressed payload. Uses $WORK for the sliced image. Needs log().
to_mountable(){
  _src="$1"
  _m0="$(od -An -tx1 -N1 "$_src" 2>/dev/null | tr -d ' ')"
  if [ "$_m0" = "30" ]; then                         # DER => Img4/IM4P wrapper
    _ol="$(img4_payload "$_src")"; [ -n "$_ol" ] || { log "  [skip] Img4 without OCTET STRING payload"; return 1; }
    _off="${_ol%% *}"; _len="${_ol##* }"
    _raw="$WORK/payload.dmg"
    tail -c +"$((_off+1))" "$_src" | head -c "$_len" > "$_raw" 2>/dev/null || return 1
    _pm="$(od -An -tx1 -N4 "$_raw" 2>/dev/null | tr -d ' ')"
    case "$_pm" in
      636f6d70|62767832|62767800) log "  [skip] Img4 payload is compressed ($_pm) — nothing to inflate on a stock Mac"; return 1;;
    esac
    printf '%s' "$_raw"
  else
    printf '%s' "$_src"                              # UDRW/UDZO/UDIF — hdiutil mounts it directly
  fi
}

# ============================================================================
# IPSW resolution — one source of the Apple IPSW URL for BOTH the tconctl ramdisk and the firmware
# bodies, instead of a hand-maintained pinned URL.
#
# Strategy (facts verified 2026-12-22): a pinned REFERENCE version (tested on hardware) serves the
# Macs it covers — fast, known-good, and it stays downloadable from the CDN after it leaves the
# catalog. The mesu catalog is consulted only to move FORWARD: when the Mac's model is not in the
# reference list, or the reference URL stops responding. So a new macOS cannot break every Mac at
# once. Callers set SELF (for ipsw_catalog.pl) unless IPSW_PARSER is exported.
# ============================================================================
# TCON_IPSW_URL — operator override (any model, used verbatim) — checked first in resolve_ipsw.
IPSW_REF_URL="${TCON_IPSW_REF_URL:-https://updates.cdn-apple.com/2026FallFCS/4686dae0-e307-41d0-91de-505318423d84/UniversalMac_27.3_26C62_Restore.ipsw}"
IPSW_REF_MODELS="${TCON_IPSW_REF_MODELS:-Mac14,7 Mac15,3 Mac15,6 Mac15,9 Mac15,12 Mac16,1 Mac16,5 Mac16,8 Mac16,12}"
IPSW_CATALOG_URL="${TCON_IPSW_CATALOG:-https://mesu.apple.com/assets/macos/com_apple_macOSIPSW/com_apple_macOSIPSW.xml}"

# is_apple_https <url> -> 0 if it is https:// on an Apple host: apple.com (catalog = mesu.apple.com)
# or cdn-apple.com (the IPSW CDN = updates.cdn-apple.com). Guards against redirects or user-info
# tricks to a non-Apple domain: the host is the authority, taken after any "user@".
is_apple_https(){
  case "$1" in https://*) ;; *) return 1;; esac
  _host=$(printf '%s' "$1" | sed -e 's|^https://||' -e 's|[/?#].*||' -e 's|^[^@]*@||' -e 's|:.*||')
  case "$_host" in
    *.apple.com|apple.com|*.cdn-apple.com|cdn-apple.com) return 0;;
    *) return 1;;
  esac
}

# _ipsw_url_live <url> -> 0 if an HTTPS Range HEAD on an Apple host succeeds.
_ipsw_url_live(){ is_apple_https "$1" || return 1; curl -f -s -I -m 15 -r 0-0 "$1" >/dev/null 2>&1; }

# resolve_ipsw <model> -> prints the IPSW FirmwareURL (exit 0) or returns 1.
#   1) reference, if the model is covered AND the reference URL is live;
#   2) otherwise the mesu catalog (parsed by model). The result must be https on an Apple host.
resolve_ipsw(){
  _model="$1"; [ -n "$_model" ] || return 1
  if [ -n "${TCON_IPSW_URL:-}" ]; then          # explicit operator override (verbatim, any model)
    is_apple_https "$TCON_IPSW_URL" || return 1
    printf '%s' "$TCON_IPSW_URL"; return 0
  fi
  case " $IPSW_REF_MODELS " in
    *" $_model "*) if _ipsw_url_live "$IPSW_REF_URL"; then printf '%s' "$IPSW_REF_URL"; return 0; fi;;
  esac
  is_apple_https "$IPSW_CATALOG_URL" || return 1
  _cat="${WORK:-${TMPDIR:-/tmp}}/ipsw_catalog.$$.xml"
  curl -fsSL -m 30 "$IPSW_CATALOG_URL" -o "$_cat" 2>/dev/null || { rm -f "$_cat"; return 1; }
  _url=$(perl "${IPSW_PARSER:-$SELF/ipsw_catalog.pl}" "$_cat" "$_model" 2>/dev/null)
  rm -f "$_cat"
  [ -n "$_url" ] || return 1
  is_apple_https "$_url" || return 1          # the catalog must point at an Apple host
  printf '%s' "$_url"
}

# ipsw_url_for_this_mac -> resolved IPSW URL for the running Mac (model from sysctl), cached once.
# Empty output + rc1 on failure (no model, or reference+catalog both unreachable).
_IPSW_RESOLVED=""
ipsw_url_for_this_mac(){
  [ -n "$_IPSW_RESOLVED" ] && { printf '%s' "$_IPSW_RESOLVED"; return 0; }
  _m=$(sysctl -n hw.model 2>/dev/null); [ -n "$_m" ] || return 1
  _IPSW_RESOLVED=$(resolve_ipsw "$_m") || return 1
  printf '%s' "$_IPSW_RESOLVED"
}
