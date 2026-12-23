#!/bin/sh
# DP855 Panel Bind
# Copyright (C) 2026 Vladislav Chuenko (b1liboba)
# SPDX-License-Identifier: GPL-3.0-or-later
# Additional terms under GPLv3 section 7 apply - see the NOTICE file.
# Functional test for the rev5 per-page rdnvm validation (tconctl_fsm.sh).
# Each NVM page read over the mailbox FSM must be EXACTLY 256B; a short frd_page would shift every
# later page in the assembler (one hex stream indexed by byte offset), and the old total-length check
# (rev4) missed that shift when a short page was followed by a full one. This drives the real FSM
# (tconctl_fsm.sh rdnvm) against a minimal fake tconctl that emulates the frd_page (cmd 0x22) register
# protocol, so it catches a BROKEN fix, not just a missing text (the rev4 lesson: guards don't do that).
. "$TESTDIR/lib.sh"
sandbox_init

FSM="$SRC/tconctl_fsm.sh"
WORK="$SB/w"; mkdir -p "$WORK"
FAKE="$SB/fake_tconctl"            # generated here (NOT in fakes/) so no other test is affected
export FAKE_STATE="$SB/fstate"

# --- minimal DP855 register/mailbox emulator for the FSM READ path (frd_page / cmd 0x22) ---
# Register R = page<<8|offset; tconctl is called as `-T DP855 -r <pg> <off> <cnt>` / `-w <pg> <off> b..`.
# A read page = 16 chunks x 16B. Status 0x494: 08 = chunk ready, 10 = last chunk. We advance the chunk
# counter on each `-w 0x04 0x94 0x88` and report 10 at the final chunk. FAKE_SHORT_PAGE (hex, e.g. 3000)
# makes that one page return FAKE_SHORT_LIMIT chunks (<16) => a short page. Data bytes = 0xAB.
cat > "$FAKE" <<'FAKE_EOF'
#!/bin/sh
ST="${FAKE_STATE:-/tmp/.fake_tconctl_state}"; NORMAL=16
while [ $# -gt 0 ]; do case "$1" in -T) shift 2;; *) break;; esac; done
op=$1; page=$2; off=$3; shift 3 2>/dev/null
chunk=0; addr=0; limit=$NORMAL
[ -s "$ST" ] && read -r chunk addr limit <"$ST"   # -s: an EMPTY state file must keep the defaults
case "$op" in
  -w)
    case "$page/$off" in
      0x03/0x70) addr=$(( (0x${4#0x}<<24)|(0x${3#0x}<<16)|(0x${2#0x}<<8)|0x${1#0x} ));;
      0x04/0x90) if [ "$4" = 0x22 ]; then chunk=0; limit=$NORMAL
                   if [ -n "${FAKE_SHORT_PAGE:-}" ] && [ "$addr" = "$(( 0x${FAKE_SHORT_PAGE} ))" ]; then limit=${FAKE_SHORT_LIMIT:-10}; fi
                 fi;;
      0x04/0x94) [ "$1" = 0x88 ] && chunk=$(( chunk+1 ));;
    esac
    printf '%s %s %s\n' "$chunk" "$addr" "$limit" >"$ST";;
  -r)
    case "$page/$off" in
      0x04/0x94) if [ "$chunk" -ge $(( limit-1 )) ]; then printf '10\n'; else printf '08\n'; fi;;
      0x03/0x70|0x04/0x88) cnt=${1:-8}; i=0; out=""; while [ "$i" -lt "$cnt" ]; do out="$out ab"; i=$(( i+1 )); done; printf '%s\n' "${out# }";;
      *) printf '00\n';;
    esac;;
esac
exit 0
FAKE_EOF
chmod +x "$FAKE"

rdnvm(){ : >"$FAKE_STATE"; rm -f "$WORK/out.bin"
  env TCONCTL="$FAKE" TCON_WORK="$WORK" FAKE_SHORT_PAGE="${1:-}" FAKE_SHORT_LIMIT="${2:-}" \
    bash "$FSM" rdnvm "$3" "$4" "$WORK/out.bin" 2>"$WORK/err"; }

# --- good: one full 256B page ---
rdnvm "" "" 0x3000 256; rc=$?
assert_rc "rdnvm: full page -> rc 0" 0 "$rc"
sz=$(wc -c <"$WORK/out.bin" 2>/dev/null | tr -d ' '); assert_eq "rdnvm: full page -> 256 bytes" 256 "$sz"
hx=$(od -An -v -tx1 "$WORK/out.bin" 2>/dev/null | tr -d ' \n')   # -v: do NOT collapse identical lines to '*'
assert_eq "rdnvm: full page -> all 0xAB (no shift)" "$(i=0; while [ $i -lt 256 ]; do printf ab; i=$((i+1)); done)" "$hx"

# --- good: two full pages (512B), per-page loop ---
rdnvm "" "" 0x3000 512; rc=$?
assert_rc "rdnvm: two full pages -> rc 0" 0 "$rc"
sz=$(wc -c <"$WORK/out.bin" 2>/dev/null | tr -d ' '); assert_eq "rdnvm: two full pages -> 512 bytes" 512 "$sz"

# --- bad: a short FIRST page must FAIL (rc!=0, no output file, diagnostic) ---
rdnvm 3000 10 0x3000 256; rc=$?
assert_rc "rdnvm: short page -> rc 1" 1 "$rc"
assert_contains "rdnvm: short page -> diagnostic" "$(cat "$WORK/err" 2>/dev/null)" "short page"
[ -f "$WORK/out.bin" ] && ex=present || ex=absent
assert_eq "rdnvm: short page -> no output file" "absent" "$ex"

# --- bad: short SECOND page of a 2-page read also fails (the exact shift the total-length check missed) ---
rdnvm 3100 8 0x3000 512; rc=$?
assert_rc "rdnvm: short 2nd page -> rc 1" 1 "$rc"
assert_contains "rdnvm: short 2nd page -> names 0x3100" "$(cat "$WORK/err" 2>/dev/null)" "0x3100"

sandbox_done
