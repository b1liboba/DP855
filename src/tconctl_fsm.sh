#!/bin/bash
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# tconctl_fsm.sh — DP855 mailbox-FSM executor over the PRISTINE Apple tconctl -r/-w (WITHOUT AMFI-off).
#   CLI-compatible with bin/tcon_av (query|rdnvm|wrnvm|flashimg|fuse|update) — same logic, different
#   transport: instead of in-process IOAVDisplayMemory (needs ad-hoc+entitlement => AMFI-off), it uses
#   register -r/-w via the stock Apple tconctl (Apple signature honours the entitlement => works in the
#   system AND in recovery, no prep). The FSM is a 1:1 port of src/tcon_av.c.
#   Register R = page<<8|offset -> `tconctl -T DP855 -r <page> <off> <cnt>` / `-w <page> <off> <b>..`.
#
#   COST: per-spawn tconctl (~5ms/call) => slow (flashimg ~tens of minutes). Channel/opcodes/CRC match tcon_av.
# Usage: tconctl_fsm.sh query | rdnvm <off_hex> <len> <out> | wrnvm <off_hex> <datafile> | flashimg <img> [skip_csv] | fuse | update <img>
set -u
TC="${TCONCTL:-/tmp/tconctl_apple}"
WORK="${TCON_WORK:-/tmp}"      # temp files (in recovery /tmp=RAM is tight -> point TCON_WORK at a stick)
[ -x "$TC" ] || { echo "no Apple tconctl: $TC (set TCONCTL=...)" >&2; exit 3; }
TT(){ "$TC" -T DP855 "$@" 2>/dev/null; }

# ---- register access: R = page<<8 | offset ----
PG(){ printf '0x%02x' $(( ($1>>8)&0xff )); }
OF(){ printf '0x%02x' $(( $1&0xff )); }
# rd1 R -> one two-digit hex value (lowercase)
rd1(){ TT -r "$(PG $1)" "$(OF $1)" 1 | awk '{print tolower($1)}'; }
# rdn R N -> N hex bytes, space-separated (lowercase)
rdn(){ TT -r "$(PG $1)" "$(OF $1)" "$2" | tr 'A-F' 'a-f'; }
# wr1 R V ; wrn R b0 b1 ... (args are 0xNN)
wr1(){ TT -w "$(PG $1)" "$(OF $1)" "$2" >/dev/null; }
wrn(){ local r=$1; shift; TT -w "$(PG $r)" "$(OF $r)" "$@" >/dev/null; }
hx(){ printf '0x%02x' "$1"; }                 # number -> 0xNN
# emit_prog DONE TOTAL -> one "@PROG done total ts" record to the status file (the dashboard reads it)
emit_prog(){ printf '@PROG %d %d %s\n' "$1" "$2" "$(date +%s)" >>"${TCON_STATUS:-/dev/stderr}"; }

# ---- mailbox cmd0 (read commands: query/fuse/status); port of tcon_av.c cmd0/waitReady/waitComp ----
st(){ rd1 0x494; }
waitReady(){ local s; for i in $(seq 1 400); do s=$(st); case "$s" in 00|08|10|20) echo "$s"; return;; esac; done; echo "$s"; }
waitComp(){ local s; for i in $(seq 1 800); do s=$(st); case "$s" in 10|08|20|40|80) [ "$s" = 80 ]||[ "$s" = 40 ]&&continue; echo "$s"; return;; esac; done; echo "$s"; }
# cmd0 cmd sub o1 o2 -> prints the final 0x494 status (hex)
cmd0(){ local cmd=$1 sub=$2 o1=$3 o2=$4
  waitReady >/dev/null; wr1 0x495 0x00
  wrn 0x490 "$(hx $o2)" "$(hx $o1)" "$(hx $sub)" "$(hx $cmd)"
  wr1 0x494 0x80; waitComp
}
# readBuf N (<=16) -> N hex bytes: 0x370(8)+0x488(up to 8)
readBuf(){ local n="${1:-0}" a
  if [ "$n" -le 8 ]; then a="$(rdn 0x370 "$n")"
  else a="$(rdn 0x370 8) $(rdn 0x488 $((n-8)))"; fi
  printf '%s' "$a"; }
# readMulti N -> N bytes in 16-byte chunks (0x494=0x88 between); port of readMulti
readMulti(){ local len="${1:-0}" off=0 out="" c s
  while [ "$off" -lt "$len" ]; do
    s=$(st); case "$s" in 08|10) :;; *) s=$(waitReady);; esac
    c=$(( len-off )); [ "$c" -gt 16 ] && c=16
    out="$out $(readBuf "$c")"; off=$(( off+c ))
    [ "$off" -lt "$len" ] && wr1 0x494 0x88
  done; printf '%s' "$out"; }

# ---- flash FSM: 0x22 read / 0xa0 erase / 0xa4 write (port of frd_page/erase/wrpage) ----
# frd_page PAGE(hex) -> 256 hex bytes (a page). Ends on status 10.
frd_page(){ local pg=$((0x$1)) s out="" g=0 a0 a1 a2 a3
  wr1 0x494 0x00
  a0=$(hx $((pg&0xff))); a1=$(hx $(((pg>>8)&0xff))); a2=$(hx $(((pg>>16)&0xff))); a3=$(hx $(((pg>>24)&0xff)))
  wrn 0x370 "$a0" "$a1" "$a2" "$a3"; wr1 0x495 0x01
  wrn 0x490 0x00 0x00 0x00 0x22; wr1 0x494 0x80
  for i in $(seq 1 80); do s=$(st); case "$s" in 08|10) break;; esac; done
  while { [ "$s" = 08 ]||[ "$s" = 10 ]; } && [ $g -lt 64 ]; do
    out="$out $(rdn 0x370 8) $(rdn 0x488 8)"
    [ "$s" = 10 ] && break
    wr1 0x494 0x88; for i in $(seq 1 80); do s=$(st); case "$s" in 08|10|20) break;; esac; done
    [ "$s" = 20 ] && break; g=$((g+1))
  done
  wr1 0x494 0x00; echo "$out"
}
# erase ADDR(dec) -> 0 ok
erase(){ local a=$1 s a0 a1 a2 a3
  wr1 0x494 0x00
  a0=$(hx $((a&0xff))); a1=$(hx $(((a>>8)&0xff))); a2=$(hx $(((a>>16)&0xff))); a3=$(hx $(((a>>24)&0xff)))
  wrn 0x370 "$a0" "$a1" "$a2" "$a3"; wr1 0x495 0x01
  wrn 0x490 0x00 0x00 0x00 0xa0; wr1 0x494 0x80
  for k in $(seq 1 8000); do s=$(st); case "$s" in 1?|10) break;; 2?|20) break;; esac
    case "$s" in 10|11|12|13|14|15|16|17|18|19|1a|1b|1c|1d|1e|1f) break;; 20|21|22|23|24|25|26|27|28|29|2a|2b|2c|2d|2e|2f) break;; esac; done
  wr1 0x494 0x00; case "$s" in 1?|10) return 0;; esac; [ $((0x$s & 0x10)) -ne 0 ] 2>/dev/null && return 0; return 1
}
# wrpage ADDR(dec) HEXFILE(512 hex chars = 256 bytes on one line) -> 0 ok ; data from $2 (hex string)
wrpage(){ local a=$1 data="$2" s a0 a1 a2 a3 i c0 c1
  wr1 0x494 0x00
  a0=$(hx $((a&0xff))); a1=$(hx $(((a>>8)&0xff))); a2=$(hx $(((a>>16)&0xff))); a3=$(hx $(((a>>24)&0xff)))
  wrn 0x370 "$a0" "$a1" "$a2" "$a3"; wr1 0x495 0x01
  wrn 0x490 0x00 0x00 0x00 0xa4; wr1 0x494 0x80
  for i in $(seq 0 15); do
    for k in $(seq 1 6000); do s=$(st); [ "$s" = 08 ] && break; [ "$((0x$s & 0x20))" -ne 0 ] 2>/dev/null && break; done
    c0=$(echo "$data" | cut -c$((i*32+1))-$((i*32+16)) | fold -w2 | sed 's/^/0x/')
    c1=$(echo "$data" | cut -c$((i*32+17))-$((i*32+32)) | fold -w2 | sed 's/^/0x/')
    wrn 0x370 $c0; wrn 0x488 $c1; wr1 0x494 0x88
  done
  local done=1; for k in $(seq 1 6000); do s=$(st); [ "$((0x$s & 0x10))" -ne 0 ] 2>/dev/null && { done=0; break; }; [ "$((0x$s & 0x20))" -ne 0 ] 2>/dev/null && break; done
  wr1 0x494 0x00; return $done
}

# bin file -> hex lines of 256 bytes (one line per page) via perl
bin2pages(){ perl -e 'local $/; open F,"<",$ARGV[0] or die; binmode F; $b=<F>; for(my $o=0;$o<length($b);$o+=256){ my $p=substr($b,$o,256); $p.=("\xff"x(256-length($p))) if length($p)<256; print unpack("H*",$p),"\n"; }' "$1"; }

case "${1:-}" in
  query)
    echo "APP=$(rd1 0x03d4)"
    echo "FUSE=$(rd1 0x10af)"
    did=$(rdn 0x3c3 6); echo "DEVID=$(echo "$did" | perl -ne 'chomp;s/\s//g;print pack("H*",$_)' 2>/dev/null)"
    echo "FWVER=$(rd1 0x496)$(rd1 0x497)"
    sd=$(cmd0 0x02 0x0f 0x01 0x00); pd=$(cmd0 0x02 0x0f 0x02 0x00)
    echo "SDOM=$([ "$sd" = 20 ]&&echo fused||echo notfused)"
    echo "PROD=$([ "$pd" = 20 ]&&echo fused||echo notfused)"
    e=$(cmd0 0x1b 0x00 0x00 0x00); if [ "$e" = 10 ]||[ "$e" = 08 ]; then echo "ECID=$(readBuf 16 | tr -d ' ')"; else echo "ECID="; fi
    n=$(cmd0 0x1d 0x00 0x00 0x00); if [ "$n" = 10 ]||[ "$n" = 08 ]; then echo "NONCE=$(readMulti 32 | tr -d ' ')"; else echo "NONCE="; fi
    ;;
  rdnvm)   # rdnvm <off_hex> <len> <out>
    off=$((0x${2#0x})); len=$3; out=$4
    base=$((off & ~0xff)); end=$((off+len)); p=$base
    : > "$out.hex"
    # rev5: validate EACH page is exactly 256B (512 hex). A short frd_page shifts every LATER page in the
    # assembler below (one hex stream indexed by byte offset) — a total-length check (rev4) misses the
    # shift when a short page is followed by a long one. Fail per-page instead, and store normalized lines.
    while [ $p -lt $end ]; do
      _ph=$(frd_page "$(printf %X $p)" | tr -dc '0-9a-fA-F')
      [ "${#_ph}" = 512 ] || { echo "rdnvm: short page $(( ${#_ph} / 2 ))/256B @0x$(printf %x $p)" >&2; rm -f "$out.hex"; exit 1; }
      printf '%s\n' "$_ph" >> "$out.hex"; p=$((p+256))
    done
    # assemble the requested range: base = the FIRST page address read (each line is exactly 256B now)
    perl -e 'my($off,$len,$base,$hx,$out)=@ARGV; open H,"<",$hx or die; local $/; my $all=<H>; $all=~s/\s+//g; my @b=($all=~/../g);
      open O,">",$out or die; binmode O; for(my $i=0;$i<$len;$i++){ my $idx=($off-$base)+$i; print O pack("C",hex($b[$idx]//"ff")); } ' \
      "$off" "$len" "$base" "$out.hex" "$out" 2>/dev/null
    rm -f "$out.hex"; echo "rdnvm 0x$(printf %x $off) $len -> $out" >&2
    ;;
  wrnvm)   # wrnvm <off_hex> <datafile> (RMW within a 4K sector)
    off=$((0x${2#0x})); df=$3
    sec=$((off & ~0xfff)); so=$((off-sec))
    dlen=$(wc -c < "$df" | tr -d ' ')
    # read the sector
    rm -f "$WORK/_sec.bin"   # drop any stale sector (prior panel on a stick / prior run) before reading
    bash "$0" rdnvm "$(printf 0x%x $sec)" 4096 "$WORK/_sec.bin" >/dev/null 2>&1 \
      || { echo "sector read failed (rdnvm rc) — refusing to erase" >&2; echo FAIL; exit 1; }
    [ -s "$WORK/_sec.bin" ] || { echo "sector read produced no file — refusing to erase" >&2; echo FAIL; exit 1; }
    # modify it (abort before erase if the merge fails)
    perl -e 'my($sec_f,$df,$so)=@ARGV; open my $s,"+<",$sec_f or die; binmode $s; open my $d,"<",$df or die; binmode $d; local $/; my $data=<$d>; seek($s,$so,0); print $s $data; close $s;' "$WORK/_sec.bin" "$df" "$so" || { echo "sector merge failed — refusing to erase" >&2; echo FAIL; exit 1; }
    erase $sec || { echo FAIL; exit 1; }
    bin2pages "$WORK/_sec.bin" > "$WORK/_sec.hex"
    rc=0; pg=0
    while read -r hexp; do
      case "$hexp" in *[!f]*) wrpage $((sec+pg*256)) "$hexp" || { echo "wrpage FAIL @$((sec+pg*256))" >&2; rc=1; };; esac
      pg=$((pg+1))
    done < "$WORK/_sec.hex"
    rm -f "$WORK/_sec.hex"
    [ "$rc" = 0 ] && echo OK || echo FAIL   # bug#4: FAIL now propagates (was: echo OK unconditionally, even on wrpage failure)
    ;;
  flashimg) # flashimg <img> [skip_csv]
    img=$2; skip="${3:-0x2000,0x1c000,0x1e000,0x3c000,0x3e000}"
    # rev7#1: refuse BEFORE the first erase if the image or its page file is not what we expect. A missing
    # file (e.g. WORK wiped mid-run by an external kill of run.sh/caffeinate) would otherwise read as 0
    # sectors and STILL print OK, sending the engine to burn an UN-written panel.
    [ -s "$img" ] || { echo "flashimg: image missing or empty: $img" >&2; echo FAIL; exit 1; }
    isz=$(wc -c < "$img" | tr -d ' ')
    nsec=$(( (isz+0xfff)/0x1000 ))
    tmpd="$WORK/_flashimg_$$"
    mkdir -p "$tmpd" && bin2pages "$img" > "$tmpd/pages.hex" \
      || { echo "flashimg: cannot build the page file in $tmpd" >&2; echo FAIL; exit 1; }
    npages=$(wc -l < "$tmpd/pages.hex" | tr -d ' ')   # real page count; an empty line WITHIN it = truncated/removed file (rev6#2)
    [ "$nsec" -gt 0 ] && [ "$npages" = "$(( (isz+255)/256 ))" ] \
      || { echo "flashimg: page file mismatch ($npages pages for $isz bytes)" >&2; echo FAIL; exit 1; }
    # progress smoothness: count in WORK UNITS (erase + wrpage), NOT pages — sectors are non-linear
    # (a data sector ~4-7s for 16 wrpages; an empty FF sector ~0.09s, erase only).
    # Weights from an HW measurement over --via tconctl (per-spawn): wrpage≈447ms, erase≈60ms (≈7.5:1).
    # Override via env TCON_WP_WEIGHT/TCON_ER_WEIGHT (other channels, e.g. --via av, time differently).
    WP_W="${TCON_WP_WEIGHT:-447}"; ER_W="${TCON_ER_WEIGHT:-60}"
    # totpg = non-FF pages (wrpage); nersec = non-skip sectors (each does one erase)
    set -- $(awk -v skip=",$skip," '
      BEGIN{ls=-1}
      { sec=int((NR-1)/16); addr=sprintf("0x%x", sec*4096); inskip=(index(skip,"," addr ",")>0);
        if(sec!=ls){ls=sec; if(!inskip) ns++} if(!inskip && $0 ~ /[^f]/) pg++ }
      END{ print pg+0, ns+0 }' "$tmpd/pages.hex")
    totpg=$1; nersec=$2
    [ "$totpg" -gt 0 ] 2>/dev/null || totpg=1
    totwork=$(( nersec*ER_W + totpg*WP_W )); [ "$totwork" -gt 0 ] 2>/dev/null || totwork=1
    si=0; dn=0
    emit_prog 0 "$totwork"   # @PROG = done/total work units (erase+wrpage); baseline record
    while [ $si -lt $nsec ]; do s=$((si*0x1000)); shex=$(printf 0x%x $s)
      case ",$skip," in *",$shex,"*) si=$((si+1)); continue;; esac
      erase $s || { echo "ERASE FAIL @$shex" >&2; echo FAIL; exit 1; }
      dn=$((dn+ER_W)); emit_prog "$dn" "$totwork"
      for p in $(seq 0 15); do
        line=$(( si*16 + p + 1 )); hexp=$(sed -n "${line}p" "$tmpd/pages.hex")
        # write only a page that has a non-FF byte; an all-FF page stays erased (saves time)
        case "$hexp" in
          ""|*[!f]*)
            if [ -z "$hexp" ]; then
              # empty line: FAIL if it falls WITHIN the real pages (file truncated/removed mid-write, e.g.
              # an external kill of run.sh/caffeinate wiped WORK) — do NOT silently skip it as if erased.
              # Only the legitimate tail of a final partial sector (line > npages, non-4K-multiple image)
              # is skipped. (rev6#2)
              if [ "$line" -le "$npages" ]; then echo "WRPAGE FAIL: empty page @$((s+p*256)) within image (truncated?)" >&2; echo FAIL; exit 1; fi
              continue
            fi
            wrpage $((s+p*256)) "$hexp" || { echo "WRPAGE FAIL @$((s+p*256))" >&2; echo FAIL; exit 1; }
            dn=$((dn+WP_W)); emit_prog "$dn" "$totwork"
            ;;
        esac
      done
      si=$((si+1))
    done
    rm -rf "$tmpd"; echo OK
    ;;
  fuse)
    sd0=$(cmd0 0x02 0x0f 0x01 0x00); pd0=$(cmd0 0x02 0x0f 0x02 0x00)
    echo "fuse BEFORE: SDOM=$sd0 PROD=$pd0 latch=$(rd1 0x10af)" >&2
    cmd0 0x83 0x0f 0x11 0x00 >/dev/null   # setSdom
    cmd0 0x83 0x0f 0x12 0x00 >/dev/null   # setProd
    sd=$(cmd0 0x02 0x0f 0x01 0x00); pd=$(cmd0 0x02 0x0f 0x02 0x00)
    echo "SDOM=$([ "$sd" = 20 ]&&echo fused||echo notfused)"
    echo "PROD=$([ "$pd" = 20 ]&&echo fused||echo notfused)"
    echo "fuse AFTER: SDOM=$sd PROD=$pd latch=$(rd1 0x10af)" >&2
    [ "$sd" = 20 ]&&[ "$pd" = 20 ]
    ;;
  update)
    echo "update over tconctl is NOT implemented in v1 (the prod path — FSM 0x97/0x98/0x9a + CRC8 4K blocks —" >&2
    echo "  is thousands of per-spawn calls, far too slow). For production use bin/tcon_av (AMFI-off)." >&2
    exit 2
    ;;
  *) sed -n '2,12p' "$0"; exit 2;;
esac
