#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# tcon_dash.sh — the DP855 flasher ORCHESTRATOR with a full-screen panel.
# Flow: CHECK (real query -> applicability) -> WARNING card (vendor 1/2/3/arrows, ENTER/ESC)
#       -> engine tcon_flasher_av.sh --one-bank --fuse (progress via @STAGE/@PROG) -> READY / ERROR.
# Background is not painted; ASCII outside UTF-8; the terminal is restored on any exit.
# Variables: DASH_DRY=1 (engine with --dry: no write/burn), TCONCTL=, TCON_WORK=, DASH_DEBUG=1 (debug log).
set -u
SELF="$(cd "$(dirname "$0")" && pwd)"
LANGSEL=en; DRYARG=0
while [ $# -gt 0 ]; do case "$1" in
  --lang) LANGSEL="${2:-en}"; shift; [ $# -gt 0 ] && shift;;   # not 'shift 2': avoids an infinite loop when --lang has no value
  --dry)  DRYARG=1; shift;;          # bug#1: honour --dry from the pipe (was ignored — only --lang was read)
  *) shift;;
esac; done
. "$SELF/ui.sh"; ui_set_lang "$LANGSEL"
TCON_DATA="$SELF/data"; . "$SELF/lib.sh"   # shared helpers (revhex, brand_of, vendors_for_xpkg)
WORK="${TCON_WORK:-/tmp}"; mkdir -p "$WORK" 2>/dev/null; KBUF="$WORK/.dk.$$"; ELOG="$WORK/engine.$$.log"; QLOG="$WORK/query.$$.log"
ESC=$(printf '\033')
ENGINE="$SELF/tcon_flasher_av.sh"; FSM="$SELF/tconctl_fsm.sh"; EPID=""; NOREBOOT=0   # globals: EPID for trap-kill (bug#2); NOREBOOT set on a failed POST-write engine (rev7#3)
STATUS="$WORK/status.$$"; export TCONCTL="${TCONCTL:-$SELF/bin/tconctl_apple}" TCON_WORK="$WORK" TCON_STATUS="$STATUS"
DRY="${DASH_DRY:-0}"; [ "$DRYARG" = 1 ] && DRY=1
# DASH_SELFTEST: print the parsed config and exit BEFORE any TTY/full-screen work (tests/diagnostics)
[ "${DASH_SELFTEST:-0}" = 1 ] && { printf 'DRY=%s LANG=%s\n' "$DRY" "$LANGSEL"; exit 0; }
DBG=""; [ "${DASH_DEBUG:-0}" = 1 ] && { DBG="$WORK/debug_$(date +%Y%m%d_%H%M%S)"; mkdir -p "$DBG" 2>/dev/null; }
dbg(){ [ -n "$DBG" ] && printf '%s %s\n' "$(date +%s)" "$*" >>"$DBG/flow.log" 2>/dev/null; return 0; }

[ -t 1 ] && DTTY=1 || DTTY=0
if [ "$DTTY" != 1 ] || [ -n "${NO_COLOR:-}" ] || [ "${TERM:-}" = dumb ]; then PLAIN=1; else PLAIN=0; fi
if [ "$UI_UTF" = 1 ]; then RUA="─"; RUB="•"; FILL="█"; REM="▒"; else RUA="-"; RUB="+"; FILL="#"; REM="-"; fi
if [ "$PLAIN" = 0 ]; then GRN="${ESC}[32m"; RED="${ESC}[31m"; YEL="${ESC}[33m"; BOLD="${ESC}[1m"; RST="${ESC}[0m"; UL="${ESC}[4m"
else GRN=; RED=; YEL=; BOLD=; RST=; UL=; fi
if [ "$UI_UTF" = 1 ]; then MARK="■"; else MARK="*"; fi
# mval <colour> <text>: a coloured marker, then the word in the terminal's OWN text colour -> readable on ANY
# background (contrast without painting the background; the selected vendor uses bold+underline, also none). (rev10#1)
mval(){ printf '%s%s%s %s%s%s' "$1" "$MARK" "$RST" "$BOLD" "$2" "$RST"; }
BW=72; BH=22; F=""; BR=1; BC=1; PREVC=0; PREVR=0
VENDOR_SEL=1; VLIST="LG SHARP BOE"; NVEN=3
PANEL_V="?"; PANEL_C="$GRN"; SERIAL="-"; DEVID="-"; XPKG="-"; DETECTED_VENDOR="?"

glyph(){ case "$1" in
  0) printf '######|##  ##|##  ##|##  ##|######';; 1) printf '  ##  | ###  |  ##  |  ##  |######';;
  2) printf '######|    ##|######|##    |######';; 3) printf '######|    ##| #####|    ##|######';;
  4) printf '##  ##|##  ##|######|    ##|    ##';; 5) printf '######|##    |######|    ##|######';;
  6) printf '######|##    |######|##  ##|######';; 7) printf '######|    ##|   ## |  ##  |  ##  ';;
  8) printf '######|##  ##|######|##  ##|######';; 9) printf '######|##  ##|######|    ##|######';;
  %) printf '##  ##|    ##|   ## |  ##  |##  ##';;
  R) printf '##### |##  ##|##### |## ## |##  ##';; E) printf '######|##    |####  |##    |######';;
  A) printf ' #### |##  ##|######|##  ##|##  ##';; D) printf '##### |##  ##|##  ##|##  ##|##### ';;
  Y) printf '##  ##|##  ##| #### |  ##  |  ##  ';;
  *) printf '      |      |      |      |      ';;
esac; }
big_row(){ _s="$1"; _r="$2"; _o=""; _i=0
  while [ "$_i" -lt ${#_s} ]; do _c=$(printf '%s' "$_s" | cut -c$((_i+1))); _g=$(glyph "$_c" | cut -d'|' -f$((_r+1)))
    _o="$_o $(printf '%s' "$_g" | sed "s/#/$FILL/g")"; _i=$((_i+1)); done; printf '%s' "$_o"; }
vlen(){ _v="$1"; printf '%s' "${#_v}"; }
make_rail(){ _w="$1"; _o=""; _n=0; while [ "$_n" -lt "$_w" ]; do _o="$_o$RUA$RUB"; _n=$((_n+2)); done; printf '%s' "$_o"; }
mkbar(){ _p="$1"; _w="$2"; _f=$(( _p*_w/100 )); _i=0; _o=""
  while [ "$_i" -lt "$_w" ]; do if [ "$_i" -lt "$_f" ]; then _o="$_o$FILL"; else _o="$_o$REM"; fi; _i=$((_i+1)); done; printf '%s' "$_o"; }
marquee(){ _w=$1; _fc=$2; _bw=8; _pr=$(( _w+_bw )); _ps=$(( _fc % _pr - _bw )); _i=0; _o=""
  while [ "$_i" -lt "$_w" ]; do if [ "$_i" -ge "$_ps" ] && [ "$_i" -lt $(( _ps+_bw )) ]; then _o="$_o$FILL"; else _o="$_o$REM"; fi; _i=$((_i+1)); done; printf '%s' "$_o"; }
put(){ F="$F${ESC}[$(( BR+$1 ));$(( BC+$2 ))H$3"; }
cen(){ _l=$(vlen "$2"); _c=$(( (BW-_l)/2 )); [ "$_c" -lt 0 ] && _c=0; put "$1" "$_c" "$3"; }
L(){ _ui_pad "$1" 8; }
bigcen(){ _t="$1"; _row="$2"; _col="$3"; r=0; while [ "$r" -lt 5 ]; do line=$(big_row "$_t" "$r"); cen $((_row+r)) "$line" "${_col}${BOLD}$line${RST}"; r=$((r+1)); done; }

restore(){ [ "$PLAIN" = 0 ] && printf '%s' "${RST}${ESC}[?25h${ESC}[?1049l"; [ -n "${STTY0:-}" ] && stty "$STTY0" </dev/tty 2>/dev/null; rm -f "$KBUF" 2>/dev/null; }
# Before the write: a signal just restores the screen and exits. DURING the irreversible write,
# run_engine sets 'trap "" INT TERM' (and the engine ignores them too), so a stray Ctrl-C cannot
# interrupt mid-write and leave a half-written panel.
trap 'restore; exit 130' INT
trap 'restore; exit 143' TERM
trap 'restore; exit 129' HUP
trap 'restore' EXIT

# ---- backend ---- (brand_of, revhex, vendors_for_xpkg come from lib.sh)
cur_vendor(){ printf '%s' "$VLIST" | cut -d' ' -f"$VENDOR_SEL"; }
# target X-package by the Mac + available vendors (brands of this X-package's device-ids in devmap)
resolve_target(){ _ch=$(ioreg -p IODeviceTree -l -w0 2>/dev/null|grep -m1 '"chip-id"'|sed -n 's/.*<\([0-9a-fA-F]*\)>.*/\1/p')
  _apc=$(printf '%d' 0x"$(revhex "$_ch")" 2>/dev/null)
  _cx=$(awk -v d="$DEVID" '$1==d{print $2}' "$SELF/data/devmap.txt"|head -1)
  _bb=$(awk -v x="$_cx" '$1==x{print $4;exit}' "$SELF/data/apmap.txt")
  XPKG=$(awk -v b="$_bb" -v c="$_apc" '$4==b&&$3==c{print $1;exit}' "$SELF/data/apmap.txt")
  VLIST=$(vendors_for_xpkg "$XPKG"); [ -n "$VLIST" ] || VLIST="LG SHARP BOE"; NVEN=$(printf '%s' "$VLIST"|wc -w|tr -d ' '); }
detect_serial(){ _fd=/System/Volumes/Hardware/FactoryData/System/Library/Caches/com.apple.factorydata
  [ -d "$_fd" ] || return 0; _h=$(ls "$_fd" 2>/dev/null | grep '^dCfg-' | sed 's/^dCfg-//'); _n=$(printf '%s\n' "$_h"|grep -c .); [ "$_n" = 1 ] || return 0; printf '%s' "$_h"; }
load_host(){ MODEL=$(sysctl -n hw.model 2>/dev/null || echo Mac); OSV=$(sw_vers -productVersion 2>/dev/null || echo '?')
  PB=$(pmset -g batt 2>/dev/null); BATT=$(printf '%s' "$PB" | grep -oE '[0-9]+%' | head -1); [ -n "$BATT" ] || BATT="--"
  case "$PB" in *'AC Power'*) AC=1; CHG=$(t val.on); CHGC="$GRN";; *) AC=0; CHG=$(t val.off); CHGC="$RED";; esac; }

frame_init(){
  SZ=$(stty size </dev/tty 2>/dev/null); ROWS=${SZ% *}; COLS=${SZ#* }
  case "$COLS" in ''|*[!0-9]*) COLS=102;; esac; case "$ROWS" in ''|*[!0-9]*) ROWS=38;; esac
  BC=$(( (COLS-BW)/2 +1 )); [ "$BC" -lt 1 ] && BC=1; BR=$(( (ROWS-BH)/2 +1 )); [ "$BR" -lt 1 ] && BR=1
  F=""; if [ "$COLS" != "$PREVC" ] || [ "$ROWS" != "$PREVR" ]; then F="${ESC}[2J"; PREVC=$COLS; PREVR=$ROWS; fi
  _cr=0; while [ "$_cr" -le "$BH" ]; do F="$F${ESC}[$(( BR+_cr ));$(( BC ))H${ESC}[K"; _cr=$((_cr+1)); done; }
too_small(){ [ "$COLS" -lt 76 ] || [ "$ROWS" -lt 24 ]; }
notice(){ m=$(t err.small); c=$(( (COLS-${#m})/2+1 )); [ "$c" -lt 1 ]&&c=1
  F="${ESC}[2J${ESC}[$((ROWS/2));${c}H${BOLD}$m${RST}"; printf '%s' "$F"; }
hdr(){
  put 0 0 "$(make_rail $BW)"; TT=" $(t dash.title) "; cen 0 "$TT" "${BOLD}$TT${RST}"
  put 2 3  "$(L "$(t lbl.status)") : $(mval "$GRN" "$(t val.online)")"
  put 3 3  "$(L "$(t lbl.panel)") : $(mval "$PANEL_C" "$PANEL_V")"
  put 4 3  "$(L "$(t lbl.vendor)") : ${BOLD}$DETECTED_VENDOR${RST}"
  put 5 3  "$(L "$(t lbl.charger)") : $(mval "$CHGC" "$CHG")"
  put 2 40 "$(L "$(t lbl.model)") : ${BOLD}$MODEL${RST}"
  put 3 40 "$(L "$(t lbl.serial)") : ${BOLD}$SERIAL${RST}"
  put 4 40 "$(L "$(t lbl.macos)") : ${BOLD}$OSV${RST}"
  put 5 40 "$(L "$(t lbl.battery)") : ${BOLD}$BATT${RST}"
  put 7 0 "$(make_rail $BW)"
  LG="$(t legal.line)"; cen 22 "$LG" "$LG"; }
vendor_row(){ _p=""; _cx=""; i=1
  for v in $VLIST; do nl=${#v}; lp=$(( (5-nl)/2 )); rp=$(( 5-nl-lp )); name="$(printf '%*s%s%*s' "$lp" '' "$v" "$rp" '')"
    if [ "$i" = "$VENDOR_SEL" ]; then _p="$_p[ $name ] "; _cx="$_cx${BOLD}${UL}[ $name ]${RST} "
    else _p="$_p  $name   "; _cx="$_cx  $name   "; fi; i=$((i+1)); done; VROW_P="$_p"; VROW_C="$_cx"; }

draw_check(){ _fc="$1"; frame_init; too_small && { notice; return; }; hdr
  cen 9 "$(t chk.wait)" "${BOLD}$(t chk.wait)${RST}"
  sc=$(printf '%s' '|/-\' | cut -c$(( _fc%4+1 )))
  cen 11 "[$(printf '%44s' '')] xx" "[$(marquee 44 "$_fc")] $sc"
  printf '%s' "$F"; }
draw_warning(){ frame_init; too_small && { notice; return; }; hdr
  cen 9 "$(t warn.title)" "${RED}${BOLD}$(t warn.title)${RST}"
  n=10; for k in warn.l1 warn.l2 warn.l3 warn.l4 warn.l5; do w=$(t $k); cen $n "$w" "$w"; n=$((n+1)); done
  cen 16 "$(t sel.vendor)" "${BOLD}$(t sel.vendor)${RST}"
  vendor_row; cen 17 "$VROW_P" "$VROW_C"
  cen 18 "$(t sel.hint)" "$(t sel.hint)"
  cen 19 "$(make_rail 34)" "$(make_rail 34)"
  lang_hint 20
  if [ "${AC:-0}" = 1 ]; then ks="$(t key.start)      $(t key.exit)"; cen 21 "$ks" "${BOLD}$(t key.start)${RST}      ${BOLD}$(t key.exit)${RST}"
  else ks="$(t warn.nocharger)      $(t key.exit)"; cen 21 "$ks" "${RED}${BOLD}$(t warn.nocharger)${RST}      ${BOLD}$(t key.exit)${RST}"; fi
  printf '%s' "$F"; }
draw_work(){ _lbl="$1"; _st="$2"; _sp="$3"; _fc="$4"; frame_init; too_small && { notice; return; }; hdr
  # overall % weighted by real time (prepare ~6s, write ~180s, burn <1s — HW v14, normal user):
  case "$_st" in 1) _B=0; _S=10;; 2) _B=10; _S=85;; 3) _B=95; _S=5;; *) _B=0; _S=100;; esac
  if [ "$_sp" -ge 0 ] 2>/dev/null; then ov=$(( _B + _sp*_S/100 )); bl="[$(mkbar "$_sp" 44)]"
  else wn=$(( _fc*4 )); [ "$wn" -gt 85 ] && wn=85; ov=$(( _B + wn*_S/100 )); sc=$(printf '%s' '|/-\'|cut -c$(( _fc%4+1 ))); bl="[$(marquee 44 "$_fc")] $sc"; fi
  SL="$(t step.of "$_st" 3)  :  $_lbl"; cen 8 "$SL" "${BOLD}$SL${RST}"
  cen 9 "[$(printf '%44s' '')]" "$bl"
  bigcen "$ov%" 11 ""
  TL=$(t lbl.total); cen 16 "$TL" "$TL"; lang_hint 17   # rev11#2: the label belongs UNDER the big total %, not between the (per-step) bar and the digits
  W1=$(t warn.lid); cen 19 "$W1" "${RED}${BOLD}$W1${RST}"; W2=$(t warn.keys); cen 20 "$W2" "${RED}${BOLD}$W2${RST}"; W3=$(t warn.dark); cen 21 "$W3" "${RED}${BOLD}$W3${RST}"
  printf '%s' "$F"; }
draw_ready(){ frame_init; too_small && { notice; return; }; hdr
  RM="$MARK $(t rdy.msg) $MARK"; cen 9 "$RM" "${GRN}${MARK}${RST} ${BOLD}$(t rdy.msg)${RST} ${GRN}${MARK}${RST}"; bigcen "READY" 11 ""
  lang_hint 17
  if [ -n "${TCON_REBOOT_FLAG:-}" ]; then ks="$(t rdy.key)      $(t key.exit)"; cen 19 "$ks" "${BOLD}$(t rdy.key)${RST}      ${BOLD}$(t key.exit)${RST}"
  else cen 19 "$(t key.exit)" "${BOLD}$(t key.exit)${RST}"; fi
  printf '%s' "$F"; }
draw_drydone(){ frame_init; too_small && { notice; return; }; hdr
  D1="$MARK $(t dry.done1)"; cen 10 "$D1" "${YEL}${MARK}${RST} ${BOLD}$(t dry.done1)${RST}"
  cen 12 "$(t dry.done2)" "$(t dry.done2)"
  cen 19 "$(t key.exit)" "${BOLD}$(t key.exit)${RST}"; printf '%s' "$F"; }
draw_error(){ frame_init; too_small && { notice; return; }; hdr
  cen 9 "$(t err.title)" "${RED}${BOLD}$(t err.title)${RST}"
  _m1=$(printf '%s' "$1" | sed -n '1p' | cut -c1-"$BW"); _m2=$(printf '%s' "$1" | sed -n '2p' | cut -c1-"$BW"); _m3=$(printf '%s' "$1" | sed -n '3p' | cut -c1-"$BW")
  cen 11 "$_m1" "${BOLD}$_m1${RST}"; [ -n "$_m2" ] && cen 12 "$_m2" "${BOLD}$_m2${RST}"; [ -n "$_m3" ] && cen 13 "$_m3" "${BOLD}$_m3${RST}"
  if [ "$NOREBOOT" = 1 ]; then _n1=$(t err.noreboot1); _n2=$(t err.noreboot2)
    cen 14 "$_n1" "${RED}${BOLD}$_n1${RST}"; cen 15 "$_n2" "${RED}${BOLD}$_n2${RST}"; fi
  cen 19 "$(t key.exit)" "${BOLD}$(t key.exit)${RST}"; printf '%s' "$F"; }

poll_key(){ dd bs=1 count=1 of="$KBUF" 2>/dev/null </dev/tty; [ -s "$KBUF" ] || { KEY=""; return 1; }
  _b=$(od -An -tx1 "$KBUF" 2>/dev/null | tr -d ' \n')
  if [ "$_b" = 1b ]; then sleep 0.01; dd bs=16 count=1 of="$KBUF" 2>/dev/null </dev/tty; _r=$(od -An -tx1 "$KBUF" 2>/dev/null | tr -d ' \n')
    case "$_r" in 5b43|4f43) KEY=RIGHT;; 5b44|4f44) KEY=LEFT;; 5b41|4f41) KEY=UP;; 5b42|4f42) KEY=DOWN;; '') KEY=ESC;; *) KEY=OTHER;; esac; return 0; fi
  case "$_b" in 20) KEY=SPACE;; 0a|0d) KEY=ENTER;; 31) KEY=K1;; 32) KEY=K2;; 33) KEY=K3;; *) KEY=OTHER;; esac; return 0; }
toggle_lang(){ [ "$UI_UTF" = 1 ] || return 0; [ "$UI_LANG" = en ] && ui_set_lang ru || ui_set_lang en; PREVC=0; }
# language hint — shown only where the other language can actually render (UTF-8); hidden in ASCII fallback
lang_hint(){ [ "$UI_UTF" = 1 ] || return 0; _h=$(t key.lang "$(t lang.other)"); cen "$1" "$_h" "$_h"; }
# drop keys typed before a screen appeared: on WARNING/READY an ENTER starts an irreversible write or a
# reboot, so a key buffered earlier must not auto-confirm it. No-op without a terminal. (rev10#2)
flush_keys(){ dd bs=1024 count=4 of=/dev/null 2>/dev/null </dev/tty; rm -f "$KBUF" 2>/dev/null; }
# A closed controlling terminal (window closed) makes open(/dev/tty) fail (ENXIO on macOS). The WAIT-screen
# key loops are non-blocking, so without this they would spin forever (caffeinate stays up, WORK never
# cleaned). run.sh's 'trap "" HUP' is inherited ignore-on-entry, so the dashboard's HUP trap can't fire
# (POSIX) — detect the dead tty directly instead. The engine's HUP survival is unaffected: run_engine
# never calls this, so the write/burn runs to completion even with the window gone. (rev5#2)
tty_alive(){ ( : </dev/tty ) 2>/dev/null; }
wait_exit(){ while :; do tty_alive || { restore; exit 129; }; if poll_key; then case "$KEY" in SPACE) toggle_lang; "$1";; ENTER|ESC) break;; esac; fi; sleep 0.08; done; }
# READY only: ENTER asks run.sh to reboot (writes the per-run marker file), ESC leaves without rebooting.
wait_ready(){ while :; do tty_alive || { restore; exit 129; }
  if poll_key; then case "$KEY" in
    SPACE) toggle_lang; draw_ready;;
    ENTER) [ -n "${TCON_REBOOT_FLAG:-}" ] && : > "$TCON_REBOOT_FLAG"; break;;
    ESC) break;;
  esac; fi; sleep 0.08; done; }

# ---- query (the real CHECK) ----
do_query(){
  bash "$FSM" query >"$QLOG" 2>/dev/null & QPID=$!   # un-wrapped: QPID = the FSM itself, so kill reaches it (not a subshell)
  fc=0; while kill -0 $QPID 2>/dev/null; do
    tty_alive || { kill $QPID 2>/dev/null; restore; exit 129; }
    draw_check "$fc"; poll_key && [ "$KEY" = SPACE ] && toggle_lang; sleep 0.12; fc=$((fc+1)); done; wait $QPID
  APP=$(sed -n 's/^APP=//p' "$QLOG"); FUSE=$(sed -n 's/^FUSE=//p' "$QLOG"); DEVID=$(sed -n 's/^DEVID=//p' "$QLOG"); }

run_engine(){
  : >"$STATUS"; : >"$ELOG"; dbg "engine_start vendor=$VENDOR dry=$DRY onebank=1 fuse=1"
  _d=""; [ "$DRY" = 1 ] && _d="--dry"; _x=""; [ -n "$XPKG" ] && [ "$XPKG" != "-" ] && _x="--xpkg $XPKG"
  # irreversible op: from ENTER (here) until the engine finishes, a keyboard Ctrl-C/Ctrl-Z must NOT tear
  # the group down. During prepare (body fetch + TSS) the engine is still a background job that ignores
  # INT (async, no job control), while run.sh + caffeinate above us do NOT ignore it — so a stray Ctrl-C
  # on prepare would kill them and orphan the engine straight into write+burn. Disable terminal signal
  # GENERATION for the whole group here (not only at the engine's later point of no return), and ignore
  # INT/TERM in the dashboard too. EPID = the engine itself (not a subshell). Restored after wait. (rev5#1)
  stty -isig </dev/tty 2>/dev/null
  trap '' INT TERM
  bash "$ENGINE" --via tconctl --one-bank --fuse --vendor "$VENDOR" $_x $_d -y >"$ELOG" 2>&1 & EPID=$!
  fc=0; last=""
  while kill -0 $EPID 2>/dev/null; do
    pr=""; stg=$(grep '@STAGE' "$STATUS" 2>/dev/null | tail -1 | awk '{print $2}')
    [ "$stg" != "$last" ] && { fc=0; last="$stg"; }
    case "$stg" in
      write) st=2; lb=$(t flow.write); pr=$(grep '@PROG' "$STATUS" 2>/dev/null|tail -1); d=$(printf '%s' "$pr"|awk '{print $2}'); tt=$(printf '%s' "$pr"|awk '{print $3}')
             if [ -n "$tt" ] && [ "$tt" -gt 0 ] 2>/dev/null; then sp=$(( d*100/tt )); else sp=0; fi;;
      finalize) st=3; lb=$(t flow.finalize); sp=-1;;
      done) break;;
      *) st=1; lb=$(t flow.prepare); sp=-1;;
    esac
    draw_work "$lb" "$st" "$sp" "$fc"
    [ -n "$DBG" ] && printf '%s stg=%s sp=%s pr=[%s]\n' "$(date +%s)" "$stg" "$sp" "$pr" >>"$DBG/progress.log" 2>/dev/null
    poll_key && [ "$KEY" = SPACE ] && toggle_lang; sleep 0.15; fc=$((fc+1))
  done
  wait $EPID; RC=$?; EPID=""   # reset so a later signal never targets a dead PID
  trap 'restore; exit 130' INT; trap 'restore; exit 143' TERM   # write done — signals safe again
  stty isig </dev/tty 2>/dev/null   # re-enable Ctrl-C generation (keeps -echo -icanon from the global init)
  if [ -n "$DBG" ]; then cp "$STATUS" "$DBG/status.log" 2>/dev/null; cp "$ELOG" "$DBG/engine.log" 2>/dev/null
    _al=$(ls -t "$SELF/logs/"av_*.log 2>/dev/null|head -1); [ -n "$_al" ] && cp "$_al" "$DBG/engine_internal.log" 2>/dev/null
    _ti=$(ls -t "$SELF/logs/"target_*.bin 2>/dev/null|head -1); [ -n "$_ti" ] && cp "$_ti" "$DBG/" 2>/dev/null
    dbg "engine_end RC=$RC"; fi
  _fail=0
  if grep -q '@ERROR' "$STATUS" 2>/dev/null; then
    _raw=$(grep '@ERROR' "$STATUS"|tail -1|sed 's/.*@ERROR *//')
    last=$(grep '@STAGE' "$STATUS" 2>/dev/null | tail -1 | awk '{print $2}')   # rev10#3: re-read the stage (a fast failure can outrun the loop's $last)
    case "$last" in write) _at=$(t err.at.write);; finalize) _at=$(t err.at.finalize);; *) _at=$(t err.at.prepare);; esac
    _w=$(printf '%s' "$_raw" | fold -s -w "$BW" 2>/dev/null); [ -n "$_w" ] || _w=$_raw   # rev11#1: fold may be absent in recovery — keep the text, don't drop it
    ERRMSG=$(printf '%s\n%s' "$_at" "$_w"); _fail=1   # rev10#4: wrap when fold exists, otherwise as-is (draw_error still cuts to BW)
  elif [ "$RC" != 0 ]; then ERRMSG="$(t err.engine)"; _fail=1; fi
  # rev7#3: failed AFTER the first write to the panel (@COMMIT) — the operator must NOT reboot
  [ "$_fail" = 1 ] && grep -q '@COMMIT' "$STATUS" 2>/dev/null && NOREBOOT=1
  return "$_fail"; }

# ================= FLOW =================
printf '%s' "${ESC}[?1049h${ESC}[?25l"; printf '%s' "${ESC}]0;$(t dash.title)${ESC}\\"
STTY0=$(stty -g </dev/tty 2>/dev/null); stty -echo -icanon min 0 time 0 </dev/tty 2>/dev/null
load_host

# --- CHECK ---
do_query

if [ "$APP" != 3b ]; then rdw_na(){ draw_error "$(t err.noalive)"; }; rdw_na; wait_exit rdw_na; restore; exit 1; fi
case "$FUSE" in
  00) PANEL_V=$(t val.virgin); PANEL_C="$GRN";;
  41) PANEL_V=$(t val.fused); PANEL_C="$RED"; redraw_err(){ draw_error "$(t ap.err.fused)"; }; redraw_err; wait_exit redraw_err; restore; exit 1;;
  *)  PANEL_V="0x$FUSE"; PANEL_C="$RED"; redraw_err2(){ draw_error "$(t err.fuse "0x$FUSE")"; }; redraw_err2; wait_exit redraw_err2; restore; exit 1;;
esac
SERIAL=$(detect_serial); [ -n "$SERIAL" ] || SERIAL="(from code)"
resolve_target
DETECTED_VENDOR=$(brand_of "$DEVID"); [ -n "$DETECTED_VENDOR" ] || DETECTED_VENDOR="?"
VENDOR_SEL=1; _i=1; for v in $VLIST; do [ "$v" = "$DETECTED_VENDOR" ] && VENDOR_SEL=$_i; _i=$((_i+1)); done
dbg "check APP=$APP FUSE=$FUSE DEVID=$DEVID XPKG=$XPKG VLIST=[$VLIST] DETECTED=$DETECTED_VENDOR SERIAL=$SERIAL"

# --- WARNING + vendor selection ---
flush_keys; draw_warning; _wc=0
while :; do
  tty_alive || { restore; exit 129; }
  if poll_key; then case "$KEY" in
    SPACE) toggle_lang; draw_warning;;
    LEFT)  VENDOR_SEL=$((VENDOR_SEL-1)); [ "$VENDOR_SEL" -lt 1 ] && VENDOR_SEL=$NVEN; draw_warning;;
    RIGHT) VENDOR_SEL=$((VENDOR_SEL+1)); [ "$VENDOR_SEL" -gt "$NVEN" ] && VENDOR_SEL=1; draw_warning;;
    K1) VENDOR_SEL=1; draw_warning;; K2) [ "$NVEN" -ge 2 ] && VENDOR_SEL=2; draw_warning;; K3) [ "$NVEN" -ge 3 ] && VENDOR_SEL=3; draw_warning;;
    ENTER) load_host; [ "${AC:-0}" = 1 ] && break; draw_warning;;    # start blocked without AC power (ER5)
    ESC) restore; exit 0;;
  esac; fi
  _wc=$((_wc+1)); [ $(( _wc % 20 )) = 0 ] && { load_host; draw_warning; }   # re-poll AC power ~1s
  sleep 0.05
done
VENDOR=$(cur_vendor); dbg "operator_chose VENDOR=$VENDOR"

# --- WORK ---
run_engine; OK=$?

if [ "${OK:-0}" = 0 ]; then
  if [ "$DRY" = 1 ]; then draw_drydone; wait_exit draw_drydone
  else PANEL_V=$(t val.fused); PANEL_C="$GRN"   # rev16: the bind is done - the header must not keep saying VIRGIN on the READY screen
    flush_keys; draw_ready; wait_ready; fi
else redraw_e(){ draw_error "${ERRMSG:-$(t err.engine)}"; }; redraw_e; wait_exit redraw_e; fi
restore
# rev16: on a failed run leave the engine's last lines in the scrollback. In the no-install mode every log is wiped
# on exit, so this is what the operator can copy into a report.
if [ "${OK:-0}" != 0 ] && [ -s "$ELOG" ]; then
  printf '\n--- %s ---\n' "$(t err.tail)" >&2; { tail -n 12 "$ELOG" 2>/dev/null || cat "$ELOG"; } | cut -c1-200 >&2
fi
# rev7#3: keep the "do not reboot" warning in the scrollback after the full-screen panel is gone
[ "$NOREBOOT" = 1 ] && printf '\n%s\n%s\n\n' "$(t err.noreboot1)" "$(t err.noreboot2)" >&2
exit 0
