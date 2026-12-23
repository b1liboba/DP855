#!/bin/bash
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# tcon_flasher_av.sh — the DP855 flasher engine. Personalizes a virgin panel of ANY generation so it
#   is indistinguishable from the Mac's native one (old panel's serial + generation to match the SoC +
#   vendor to match the glass). Two transports via --via: in-process IOAVDisplayMemory (tcon_av, needs
#   AMFI-off) or the register mailbox FSM over the stock Apple tconctl (tconctl_fsm.sh, no AMFI-off).
#
# PIPELINE (single pass, NO reboot in the middle):
#   1 virgin panel in the Mac (app 0x03d4=3B, fuse=00); 2 old panel serial (auto from the Mac's
#   FactoryData, or --serial); 3 read chip+Mac, fetch the ticket (query+TSS), write the serial, build
#   the INIT image (NVM_IMAGE+ticket+nonce+init) and flashimg it (keeping serial + the glass calibration);
#   4 --fuse: burn SDOM+PROD IMMEDIATELY (app still alive); 5 ONLY THEN — reboot by hand.
#   IMPORTANT: a reboot / power loss BEFORE the burn kills the app (prod ticket != still-virgin silicon).
#
# Usage: ./tcon_flasher_av.sh [--serial '<old serial>'] [--fuse] [--dry] [--xpkg XNNNN] [--vendor BOE|LG|SHARP] [--target-devid A4105x] [--bb N] [--via av|tconctl] [--one-bank] [-y]
#   --serial is OPTIONAL: if omitted (virgin), the short serial is auto-detected from the Mac's
#   FactoryData (dCfg-<serial>); a short prefix is enough (the Mac matches a native panel by Panel_ID up to the first '+').
set -u
SELF="$(cd "$(dirname "$0")" && pwd)"
TCON_DATA="$SELF/data"; . "$SELF/lib.sh"   # shared helpers (revhex, brand_of)
WORK="${TCON_WORK:-/tmp/tcon_av_work}"; mkdir -p "$WORK"   # recovery: /tmp=RAM -> point TCON_WORK at a stick
BB_CHIP=2133; GUID="40A0DDD2-77F8-4392-B4A3-1E7304206516"
# The firmware body is fetched from the IPSW resolved per-Mac by lib.sh (reference -> mesu catalog);
# no hand-maintained pin. TCON_IPSW_URL overrides; a local TCON_IPSW dir is used first when set.

SERIAL=""; DOFUSE=0; DRY=0; XPKG_OV=""; VENDOR_OV=""; TDEVID_OV=""; BB_OV=""; YES=0; VIA="av"; ONEBANK=0
while [ $# -gt 0 ]; do case "$1" in
  --serial) SERIAL="$2"; shift 2;; --fuse) DOFUSE=1; shift;; --dry) DRY=1; shift;;
  --xpkg) XPKG_OV="$2"; shift 2;; --vendor) VENDOR_OV="$(echo "$2"|tr a-z A-Z)"; shift 2;;
  --target-devid) TDEVID_OV="$2"; shift 2;; --bb) BB_OV="$2"; shift 2;; -y) YES=1; shift;;
  --via) VIA="$2"; shift 2;;   # av (in-process tcon_av, needs AMFI-off) | tconctl (mailbox FSM over Apple tconctl, no AMFI-off)
  --one-bank) ONEBANK=1; shift;;   # write only slot A + "selected A" (block1 erased), leave slot B — ~42% faster; default off = both banks
  -h|--help) sed -n '2,20p' "$0"; exit 0;; *) echo "unknown argument: $1"; exit 2;;
esac; done

LOGDIR="$SELF/logs"; mkdir -p "$LOGDIR" 2>/dev/null || { LOGDIR=/tmp/tcon_av_work/logs; mkdir -p "$LOGDIR"; }
LOG="$LOGDIR/av_$(date +%Y%m%d_%H%M%S).log"; exec > >(tee -a "$LOG") 2>&1
echo "log: $LOG"
say(){ printf "\n=== %s ===\n" "$*"; }
# stage/error markers -> the TCON_STATUS status file (line-buffered, real-time for the dashboard) + the log
stage(){ _ts=$(date +%s); [ -n "${TCON_STATUS:-}" ] && printf '@STAGE %s %s\n' "$1" "$_ts" >>"$TCON_STATUS"; printf '@STAGE %s %s\n' "$1" "$_ts"; }
COMMITTED=0   # rev7#3: becomes 1 at the first write to the panel; after that a failure must warn "do not reboot"
die(){ [ -n "${TCON_STATUS:-}" ] && printf '@ERROR %s\n' "$*" >>"$TCON_STATUS"; printf '@ERROR %s\n' "$*"; printf "\n[FAIL] %s\n" "$*"
  [ "$COMMITTED" = 1 ] && printf '\n  !!! THE PANEL IS NOT FINISHED. DO NOT reboot, power off or close the lid.\n  !!! Keep the charger connected and run the tool again NOW.\n'
  exit 1; }
ask(){ [ "$YES" = 1 ] && return 0; printf "  %s [y/N] " "$1"; a=""; read -r a </dev/tty 2>/dev/null || return 1; [ "$a" = y ]||[ "$a" = Y ]; }
# revhex() comes from lib.sh (sourced above)
# auto-detect the short serial from the Mac's FactoryData (dCfg-<serial>, which the Mac is bound to).
# world-readable (no sudo). Returns a serial ONLY if there is exactly one dCfg-* (else empty = ambiguous).
# A short prefix is enough: the Mac recognizes a native panel by Panel_ID up to the first '+' (HW-confirmed).
detect_serial_from_mac(){
  local fd=/System/Volumes/Hardware/FactoryData/System/Library/Caches/com.apple.factorydata
  [ -d "$fd" ] || return 0
  local hits n; hits=$(ls "$fd" 2>/dev/null | grep '^dCfg-' | sed 's/^dCfg-//')
  n=$(printf '%s\n' "$hits" | grep -c .); [ "$n" = 1 ] || return 0
  printf '%s' "$hits"
}

# ---------- 0. preflight ----------
say "0. environment ($(sw_vers -productVersion 2>/dev/null))"
[ "$(uname -m)" = arm64 ] || die "not Apple Silicon."
# rev6#1: remember whether we started with a controlling terminal, so right before the irreversible write
# we can tell a window-close-during-prep (full-screen mode) from a legitimate headless run (ssh/pipeline).
TTY0=0; ( : </dev/tty ) 2>/dev/null && TTY0=1
[ -n "${TCON_ENGINE_PIDFILE:-}" ] && echo $$ > "$TCON_ENGINE_PIDFILE" 2>/dev/null   # rev7#1: mark the engine alive so run.sh/loader won't wipe WORK/scripts under it
if [ "$VIA" = av ]; then
  csrutil status 2>/dev/null | grep -qi disabled || echo "  [warn] SIP not disabled (prep.sh off)."
  BA="$(nvram boot-args 2>/dev/null|cut -f2-) $(nvram "$GUID:boot-args" 2>/dev/null|cut -f2-)"
  echo "$BA"|grep -qi amfi_get_out_of_my_way || echo "  [warn] AMFI not disabled (prep.sh off)."
  NEED="src/tcon_av.c src/av_ent.plist"
else
  echo "  --via tconctl: NO AMFI-off/SIP-off (the stock Apple tconctl honours the entitlement) — no prep, works in the system and in recovery"
  NEED="tconctl_fsm.sh"
fi
for f in $NEED b64.pl data/devmap.txt data/devbrand.txt data/apmap.txt data/dgst.txt; do
  [ -f "$SELF/$f" ] || die "missing bundle file: $f"; done
SUDO=sudo; if [ "$(id -u)" = 0 ] || ! command -v sudo >/dev/null 2>&1; then SUDO=""; echo "  root (recovery) — no sudo needed"; fi
if [ -n "$SUDO" ]; then
  if ! sudo -n true 2>/dev/null; then echo "  root needed:"; sudo -v || die "sudo not authorized."; fi
  ( while true; do sudo -n true 2>/dev/null; sleep 30; kill -0 $$ 2>/dev/null||exit; done ) & KA=$!; trap 'kill $KA 2>/dev/null' EXIT
fi

# ---------- 1. executor ----------
say "1. executor (--via $VIA)"
if [ "$VIA" = tconctl ]; then
  # mailbox FSM over the PRISTINE Apple tconctl -r/-w — no AMFI-off. Do NOT re-sign tconctl!
  TCPATH="${TCONCTL:-$SELF/bin/tconctl_apple}"; [ -x "$TCPATH" ] || TCPATH=/tmp/tconctl_apple
  [ -x "$TCPATH" ] || die "no Apple tconctl (bin/tconctl_apple or /tmp/tconctl_apple; set TCONCTL=...)."
  verify_tconctl "$TCPATH" || die "tconctl at $TCPATH is not a genuine Apple-signed com.apple.tconctl — refusing to run an unverified binary as root."
  AV(){ $SUDO env TCONCTL="$TCPATH" TCON_WORK="$WORK" TCON_STATUS="${TCON_STATUS:-}" bash "$SELF/tconctl_fsm.sh" "$@"; }   # rev12: pass TCON_STATUS through sudo (env_reset drops it) so @PROG reaches the file -> the bar fills under a normal user
  echo "  Apple tconctl: $TCPATH (no AMFI-off, system/recovery); shim tconctl_fsm.sh"
  echo "  [note] update (prod re-personalization) over tconctl not implemented (slow) — for prod use --via av"
else
  if [ -f "$SELF/bin/tcon_av" ]; then
    cp "$SELF/bin/tcon_av" "$WORK/tcon_av"; echo "  prebuilt bin/tcon_av (cross-version arm64)"
  elif xcode-select -p >/dev/null 2>&1 && cc -O2 -o "$WORK/tcon_av" "$SELF/src/tcon_av.c" -framework IOKit -framework CoreFoundation 2>"$WORK/cc.err"; then
    echo "  built from src (dev Mac with CLT)"
  else
    die "no bin/tcon_av and no CLT to build it"
  fi
  codesign -s - --entitlements "$SELF/src/av_ent.plist" -f "$WORK/tcon_av" 2>/dev/null || die "codesign tcon_av"
  AV(){ $SUDO "$WORK/tcon_av" "$@"; }
  echo "  ok"
fi

# ---------- 2. chip ----------
stage prepare
say "2. chip (query over IOAVDisplayMemory)"
Q="$(AV query)" || die "tcon_av query failed (no tcon-registers / entitlement?)"
APP=$(echo "$Q"|sed -n 's/^APP=//p'); CHIPFUSE=$(echo "$Q"|sed -n 's/^FUSE=//p')
DEVID=$(echo "$Q"|sed -n 's/^DEVID=//p'); ECID_HEX=$(echo "$Q"|sed -n 's/^ECID=//p'); NONCE_HEX=$(echo "$Q"|sed -n 's/^NONCE=//p')
echo "  app=$APP fuse=$CHIPFUSE pre-load device-id=$DEVID"
echo "  ECID=$ECID_HEX"; echo "  nonce=$NONCE_HEX"
[ "$APP" = 3b ] || die "app=$APP (not 3B) — command channel inactive (need a working panel with a loaded app)."
case "$CHIPFUSE" in
  00) MODE=virgin;;   # clean silicon: serial + flashimg(0xA4) + burn
  41) MODE=prod;;     # fused: re-personalization via the official update (0x98/0x9a); serial/Panel_ID not written
  *)  die "unexpected fuse 0x$CHIPFUSE (expected 00=virgin or 41=prod).";;
esac
echo "  MODE: $MODE"
[ -n "$ECID_HEX" ] && [ -n "$NONCE_HEX" ] || die "ECID/nonce not read."

# ---------- 3. Mac ----------
say "3. Mac"
CH=$(ioreg -p IODeviceTree -l -w0 2>/dev/null|grep -m1 '"chip-id"'|sed -n 's/.*<\([0-9a-fA-F]*\)>.*/\1/p')
BD=$(ioreg -p IODeviceTree -l -w0 2>/dev/null|grep -m1 '"board-id"'|sed -n 's/.*<\([0-9a-fA-F]*\)>.*/\1/p')
APC=$(printf '%d' 0x$(revhex "$CH")); APB=$(printf '%d' 0x$(revhex "$BD"))
echo "  ApChipID=$APC ApBoardID=$APB"

# ---------- 4. panel: vendor + line ----------
say "4. panel"
CURX=$(awk -v d="$DEVID" '$1==d{print $2}' "$SELF/data/devmap.txt"|head -1)
BB=$(awk -v x="$CURX" '$1==x{print $4;exit}' "$SELF/data/apmap.txt"); [ -n "$BB_OV" ] && BB="$BB_OV"
VENDOR=$(awk -v d="$DEVID" '$1==d{print toupper($3)}' "$SELF/data/devbrand.txt"|head -1); [ -n "$VENDOR_OV" ] && VENDOR="$VENDOR_OV"
echo "  pre-load device-id=$DEVID -> $CURX -> bb=$BB, vendor=$VENDOR"
# panel model @0x3000 (on a virgin/pre-flashed panel this may be from the PRE-FLASH, not the physical glass!)
# rev17: no `strings` here - on a Mac without the developer tools /usr/bin/strings is a stub that pops up
# "install the command line developer tools" in the middle of the write. tr + awk are stock everywhere.
MODEL=""; AV rdnvm 0x3000 24 "$WORK/model.bin" >/dev/null 2>&1 && MODEL=$(LC_ALL=C tr -c '[:print:]' '\n' <"$WORK/model.bin" 2>/dev/null | awk 'length($0)>=3{print; exit}')
[ -n "$MODEL" ] && echo "  model@0x3000: '$MODEL'"
if [ -z "$VENDOR_OV" ]; then
  echo "  !!! VERIFY THE BRAND: '$VENDOR' was derived ONLY from the pre-load device-id ($DEVID) [+model@0x3000]."
  echo "      On a virgin/pre-flashed panel the device-id and model may be from the PRE-FLASH and LIE about the brand."
  echo "      Check the physical brand by the GLASS code/part number; on a mismatch rerun with"
  echo "      --vendor LG|SHARP|BOE  (e.g. physically LG but detected SHARP -> --vendor LG)."
else
  echo "  (brand set manually: --vendor $VENDOR)"
fi
[ -n "$BB" ] || die "cannot determine bb (pass --bb)."; [ -n "$VENDOR" ] || die "cannot determine vendor (pass --vendor)."

# ---------- 5. pick the X-package BY THE MAC + target-devid ----------
say "5. firmware choice BY THE MAC: (bb=$BB, ApChipID=$APC)"
if [ -n "$XPKG_OV" ]; then XPKG="$XPKG_OV"; else XPKG=$(awk -v bb="$BB" -v c="$APC" '$4==bb&&$3==c{print $1;exit}' "$SELF/data/apmap.txt"); fi
[ -n "$XPKG" ] || die "no X-package for (bb=$BB,ApChipID=$APC). Pass --xpkg."
BBRD=$(awk -v x="$XPKG" '$1==x{print $4;exit}' "$SELF/data/apmap.txt")
DGST=$(awk -v x="$XPKG" '$1==x{print $2}' "$SELF/data/dgst.txt"|head -1)
XBIN="$SELF/firmware/$XPKG.bin"
# --- resolve the BODY: locally (bundle) or fetch from the IPSW (local TCON_IPSW / Range by pin) ---
if [ ! -f "$XBIN" ]; then
  say "5b. body $XPKG not in the bundle — fetching from the IPSW"
  [ -f "$SELF/fetch_body.sh" ] || die "no fetch_body.sh (cannot fetch the body)."
  FBDIR="$WORK/firmware"; mkdir -p "$FBDIR"; XBIN="$FBDIR/$XPKG.bin"; DG="$FBDIR/$XPKG.dgst"
  rm -f "$XBIN" "$DG"   # bug#7: always re-fetch + re-verify (never trust a stale cached body)
  if [ -n "${TCON_IPSW:-}" ]; then echo "  source: local IPSW $TCON_IPSW"; SRC_ARGS="--ipsw $TCON_IPSW"
  else _ipu=$(ipsw_url_for_this_mac) || die "could not resolve the IPSW URL (reference/catalog unreachable)."
       echo "  source: Range $_ipu"; SRC_ARGS="--url $_ipu"; fi
  DGST_OUT="$DG" bash "$SELF/fetch_body.sh" --xpkg "$XPKG" $SRC_ARGS --out "$XBIN" --verify >&2 \
    || die "fetching body $XPKG from the IPSW failed."
  [ -s "$DG" ] && { DGST="$(cat "$DG")"; echo "  DGST from the IPSW manifest: ${DGST:0:16}.."; }
fi
# The DGST from the manifest beside the body (Xnnnn.bin.plist) wins over dgst.txt — current version (portable/stick)
MANIF="$(dirname "$XBIN")/$XPKG.bin.plist"
if [ -f "$MANIF" ]; then MD="$(plutil -extract 'Baobab,TCON.Digest' raw -o - "$MANIF" 2>/dev/null | tr -d '[:space:]')"; [ -n "$MD" ] && DGST="$MD"; fi
# target-devid: the BRAND is a property of the device-id, NOT of the XPKG. Take the body from the XPKG blob
# by the panel's physical brand, without requiring an (XPKG,brand) row in devbrand.txt. Priority: the panel's
# own pre-load device-id (same line); otherwise the first device-id of the needed brand whose body is in XPKG.bin.
has_body(){ [ -f "$XBIN" ] && plutil -extract "1.device_id.$1.NVM_IMAGE.Payload" raw -o /dev/null "$XBIN" 2>/dev/null; }
# brand_of() comes from lib.sh (sourced above; uses $TCON_DATA)
TDEVID=""
if [ -n "$TDEVID_OV" ]; then TDEVID="$TDEVID_OV"
elif has_body "$DEVID" && [ "$(brand_of "$DEVID")" = "$VENDOR" ]; then TDEVID="$DEVID"   # own pre-load devid ONLY if its brand == the chosen one (else force --vendor)
else for d in $(awk -v v="$VENDOR" 'toupper($3)==v{print $1}' "$SELF/data/devbrand.txt"); do
       has_body "$d" && { TDEVID="$d"; break; }
     done
fi
# sanity: auto-resolution must not yield a target-devid of a FOREIGN brand (catches pre-load device-id vs --vendor mismatch)
if [ -z "$TDEVID_OV" ] && [ -n "$TDEVID" ] && [ -n "$(brand_of "$TDEVID")" ] && [ "$(brand_of "$TDEVID")" != "$VENDOR" ]; then
  die "target-devid $TDEVID = $(brand_of "$TDEVID") != chosen vendor $VENDOR (mismatch; pass --target-devid explicitly)."
fi
echo "  XPKG=$XPKG  target-devid=$TDEVID ($VENDOR)  Ap=$APB/$APC bb=$BBRD  DGST=${DGST:0:16}.."
[ -f "$XBIN" ] || die "no firmware $XBIN."; [ -n "$DGST" ] && [ -n "$TDEVID" ] || die "no DGST/target-devid."

# ---------- 6. old panel serial (VIRGIN only; on prod the update does not write it) ----------
if [ "$MODE" = virgin ]; then
  say "6. old panel serial"
  if [ -z "$SERIAL" ]; then
    AUTOSN="$(detect_serial_from_mac)"
    if [ -n "$AUTOSN" ]; then
      echo "  auto-detected from the Mac: FactoryData dCfg-$AUTOSN (short binding serial)"
      ask "use the serial from the Mac ($AUTOSN)?" && SERIAL="$AUTOSN"
    else
      echo "  auto-detect: no single dCfg-* in FactoryData (0 or >1) — enter manually"
    fi
  fi
  if [ -z "$SERIAL" ]; then printf "  enter the serial from the old panel code (or a short prefix): "; read -r SERIAL </dev/tty; fi
  [ -n "$SERIAL" ] || die "a serial is required (virgin)."
  SLEN=${#SERIAL}; [ "$SLEN" -le 127 ] || die "serial $SLEN bytes > 127 (multi-page not supported yet)."
  echo "  serial ($SLEN bytes): $SERIAL"
else
  say "6. serial — SKIP (prod: the update does not write Panel_ID)"
fi

# ---------- 7. ticket (TSS on the live ECID/nonce) ----------
say "7. TSS ticket (ECID/nonce from query, X=$XPKG)"
ECID_B64=$(perl "$SELF/b64.pl" enc "$ECID_HEX"); NONCE_B64=$(perl "$SELF/b64.pl" enc "$NONCE_HEX")
cat > "$WORK/req.plist" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>@BBTicket</key><true/><key>@Baobab,Ticket</key><true/>
<key>@HostPlatformInfo</key><string>mac</string><key>@VersionInfo</key><string>libauthinstall-1155.0.5</string>
<key>ApBoardID</key><integer>$APB</integer><key>ApChipID</key><integer>$APC</integer>
<key>ApProductionMode</key><true/><key>ApSecurityMode</key><true/>
<key>Baobab,BoardID</key><integer>$BBRD</integer><key>Baobab,ChipID</key><integer>$BB_CHIP</integer>
<key>Baobab,ECID</key><data>$ECID_B64</data><key>Baobab,Life</key><integer>15</integer>
<key>Baobab,ManifestEpoch</key><integer>0</integer><key>Baobab,ProductionMode</key><true/>
<key>Baobab,SecurityDomain</key><integer>1</integer>
<key>Baobab,TCON</key><dict><key>Digest</key><data>$DGST</data><key>EPRO</key><true/></dict>
<key>Baobab,UpdateNonce</key><data>$NONCE_B64</data>
</dict></plist>
XML
plutil -lint "$WORK/req.plist" >/dev/null || die "req.plist invalid."
rm -f "$WORK/resp.txt"   # bug#3: never mistake a STALE response (prior run, same WORK) for this one
curl -s -m 30 -H 'Content-type: text/xml; charset="utf-8"' -H 'User-Agent: InetURL/1.0' -H 'Expect:' \
  --data-binary @"$WORK/req.plist" 'https://gs.apple.com/TSS/controller?action=2' -o "$WORK/resp.txt" \
  || die "TSS request failed (network/VPN/proxy?) — no response received."
grep -q 'STATUS=0' "$WORK/resp.txt" 2>/dev/null || { head -c 300 "$WORK/resp.txt" 2>/dev/null|tr '&' '\n'|grep -iE 'STATUS|MESSAGE'|sed 's/^/  /'; die "TSS refused."; }
R=$(cat "$WORK/resp.txt"); printf "%s" "${R#*REQUEST_STRING=}" > "$WORK/resp.plist"
plutil -extract "Baobab,Ticket" raw -o - "$WORK/resp.plist" 2>/dev/null | perl "$SELF/b64.pl" dec > "$WORK/tk.der"
TSZ=$(wc -c <"$WORK/tk.der"); [ "$TSZ" -gt 100 ] || die "ticket empty."
cp "$WORK/req.plist" "$WORK/tk.der" "$LOGDIR/" 2>/dev/null
echo "  ticket $TSZ bytes (STATUS=0)"

# ---------- 8. build the INIT image ----------
say "8. build INIT image ($XPKG/$VENDOR, target-devid=$TDEVID)"
plutil -extract "1.device_id.$TDEVID.NVM_IMAGE.Payload" raw -o "$WORK/nvm.b64" "$XBIN" 2>/dev/null || die "plutil extract NVM_IMAGE[$TDEVID]"
perl "$SELF/b64.pl" dec < "$WORK/nvm.b64" > "$WORK/target.bin"
NSZ=$(stat -f%z "$WORK/target.bin"); echo "  body $NSZ bytes"
[ "$NSZ" -ge "$((0x61000))" ] || die "body too small ($NSZ)."
perl -e 'my $f=$ARGV[0];open(my $h,"+<",$f)or die;binmode $h;
  seek($h,0x08,0);print $h "\xff"x8; seek($h,0x1000,0);print $h "\xff"x16; seek($h,0x54000,0);print $h "\xaa\x55".("\x00"x254); close($h);' "$WORK/target.bin"
dd if="$WORK/tk.der" of="$WORK/target.bin" bs=1 seek=$((0xB000)) conv=notrunc 2>/dev/null
[ "$ONEBANK" = 1 ] || dd if="$WORK/tk.der" of="$WORK/target.bin" bs=1 seek=$((0x2B000)) conv=notrunc 2>/dev/null   # slot B ticket — only in "both banks" mode
perl -e 'print pack("H*",$ARGV[0])' "$NONCE_HEX" | dd of="$WORK/target.bin" bs=1 seek=$((0x5C000)) conv=notrunc 2>/dev/null
HAS=$(perl -e 'local $/;open F,$ARGV[0];$b=<F>;print(index($b,"\x12\x34\x56\x78")>=0?"BAD":"ok")' "$WORK/target.bin")
echo "  image: devid=$(dd if="$WORK/target.bin" bs=1 skip=$((0xa102)) count=6 2>/dev/null)  12345678=$HAS  ticket@B000=$(dd if="$WORK/target.bin" bs=1 skip=$((0xB006)) count=4 2>/dev/null)"
[ "$HAS" = ok ] || die "the 12345678 marker is still in the image."
cp "$WORK/target.bin" "$LOGDIR/target_${TDEVID}.bin"

# ---------- plan ----------
BANKMSG=$([ "$ONEBANK" = 1 ]&&echo "slot A ONLY (\"selected A\", slot B untouched, ~42% faster)"||echo "BOTH slots A+B (robust A/B spare)")
say "PLAN ($MODE)"
if [ "$MODE" = virgin ]; then cat <<P
  mode:      VIRGIN (clean silicon 0x10af=00)
  mac:       $(sysctl -n hw.model) (ApChipID $APC, ApBoardID $APB)
  panel:     vendor=$VENDOR bb=$BB pre-load=$DEVID  ->  firmware $XPKG target-devid=$TDEVID
  bank:      $BANKMSG
  serial:    $SERIAL ($SLEN bytes -> 0x2000, the physical panel tail is kept)
  keep:      physical panel calibration (0x1C000/0x1E000/0x3C000/0x3E000 are skipped)
  write:     flashimg (direct 0xA4, sector by sector)
  burn:      $([ "$DOFUSE" = 1 ]&&echo "YES — SDOM+PROD right after the write, BEFORE reboot (IRREVERSIBLE)"||echo "no (do NOT reboot before the burn; add --fuse)")
P
else cat <<P
  mode:      PROD / fused (0x10af=41) — re-personalization
  mac:       $(sysctl -n hw.model) (ApChipID $APC, ApBoardID $APB)
  panel:     vendor=$VENDOR bb=$BB pre-load=$DEVID  ->  firmware $XPKG target-devid=$TDEVID
  write:     official FW-update FSM (0x97/0x98/0x9a + ticket in the image at 0xB000)
  serial:    NOT written (the update does not touch 0x2000/Panel_ID — programmer only)
  burn:      not needed (the chip is already fused)
P
fi
[ "$DRY" = 1 ] && { stage done; say "DRY: image in $LOGDIR, nothing was written"; exit 0; }
ask "proceed with the write ($MODE)?" || die "cancelled."
# rev6#1: a window close during prep (body fetch / TSS) leaves the whole chain alive (it inherits ignore-
# HUP), so without this the engine would march into the irreversible write with no screen. If we started
# with a controlling terminal and it is now gone, the operator closed the window to cancel — abort BEFORE
# the point of no return (nothing is written or fused yet). Headless (TTY0=0) runs are not affected.
if [ "$TTY0" = 1 ] && ! ( : </dev/tty ) 2>/dev/null; then die "controlling terminal lost during prep — aborting BEFORE the irreversible write."; fi
# from here the operation is IRREVERSIBLE (serial -> flashimg -> OTP). Ignore INT/TERM/HUP so a stray
# Ctrl-C cannot interrupt mid-write and leave the panel half-erased; let write+burn run to completion.
# point of no return. 'trap ""' alone is NOT enough: caffeinate/run.sh above us don't ignore INT, so a
# keyboard Ctrl-C still tears the group down. Disable terminal signal generation (Ctrl-C/Ctrl-Z) session-
# wide AND ignore INT/TERM/HUP here; restore the tty on exit (keeping the sudo-keepalive cleanup).
_SNR=$(stty -g </dev/tty 2>/dev/null)
trap '[ -n "$_SNR" ] && stty "$_SNR" </dev/tty 2>/dev/null; [ -n "${KA:-}" ] && kill $KA 2>/dev/null' EXIT
stty -isig </dev/tty 2>/dev/null
trap '' INT TERM HUP
echo "  !!! writing — DO NOT interrupt (Ctrl-C disabled); keep the charger, do not close the lid"

if [ "$MODE" = prod ]; then
  # ========== PROD: re-personalization via the official FW-update ==========
  say "9. PROD: official FW-update (0x97/0x98/0x9a; serial/Panel_ID NOT written)"
  AV update "$WORK/target.bin" || die "update failed (see the FW-API error above)."
  echo "  app after update = $(AV query|sed -n 's/^APP=//p')"
  printf "\n[OK] DONE (prod): %s/%s written via the update path, ticket under the chip ECID.\n   Reboot the Mac. Panel_ID unchanged (use a programmer if needed).\n" "$XPKG" "$VENDOR"
  exit 0
fi

# ========== VIRGIN: serial + flashimg + burn ==========
# ---------- 9. write serial ----------
COMMITTED=1; [ -n "${TCON_STATUS:-}" ] && printf '@COMMIT\n' >>"$TCON_STATUS"   # rev7#3: first write to the panel — a reboot before the burn now bricks it
stage write   # rev9: the serial write is already the write phase — a serial failure must read as "write", not "prepare"
say "9. serial -> 0x2000 (RMW, tail kept)"
printf '%s' "$SERIAL" > "$WORK/ser.bin"
[ "$(AV wrnvm 0x2000 "$WORK/ser.bin")" = OK ] || die "writing the serial failed."
echo "  OK"

# ---------- 10. flash the image ----------
say "10. flash the INIT image (flashimg, skipping serial+calibration)"
if [ "$ONEBANK" = 1 ]; then
  # ONE BANK: skip = base (serial+calibration A) + ALL of slot B (0x26000..0x45fff, 32 x 4K sectors)
  SKIP="0x2000,0x1c000,0x1e000"
  for s in $(seq $((0x26000)) $((0x1000)) $((0x45000))); do SKIP="$SKIP,$(printf 0x%x "$s")"; done
  echo "  ONE BANK mode: slot B (0x26000-0x45fff) skipped (untouched), writing only slot A + shared"
  [ "$(AV flashimg "$WORK/target.bin" "$SKIP")" = OK ] || die "flashing failed."
else
  [ "$(AV flashimg "$WORK/target.bin")" = OK ] || die "flashing failed."
fi
echo "  app after write = $(AV query|sed -n 's/^APP=//p') (expect 3b; do NOT reboot before the burn)"

# ---------- 11. burn ----------
if [ "$DOFUSE" != 1 ]; then
  say "DONE (virgin, no burn)"
  printf "\n[OK] %s/%s written, app alive. Do NOT reboot — a reboot without the burn kills the app.\n" "$XPKG" "$VENDOR"
  printf "   Full provisioning: rerun with --fuse (burn BEFORE reboot).\n"; exit 0
fi
stage finalize
say "11. BURN OTP (app alive, IRREVERSIBLE)"
echo "  !!! VERIFY BEFORE THE IRREVERSIBLE BURN: firmware $XPKG / brand $VENDOR / target-devid $TDEVID"
echo "      does the brand match the PHYSICAL glass (code/part number)? If not — do NOT burn, reflash with --vendor."
ask "burn SDOM+PROD OTP IRREVERSIBLY (reboot by hand afterwards)?" || die "burn cancelled (image was written)."
FR="$(AV fuse)"; echo "$FR"
echo "$FR"|grep -q 'SDOM=fused' && echo "$FR"|grep -q 'PROD=fused' \
  && { stage done; printf "\n[OK] DONE: %s/%s written + OTP fused (SDOM+PROD). app alive.\n   Reboot the Mac — the panel comes up as native.\n" "$XPKG" "$VENDOR"; } \
  || die "burn not confirmed (SDOM/PROD != fused). app=$(AV query|sed -n 's/^APP=//p')."
